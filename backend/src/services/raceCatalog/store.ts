import { Prisma } from "@prisma/client";
import { getPrismaClient } from "../prisma.js";
import { assertPublishable, normalizeSearch, revisionId, prepareDocument, prepareYearAssociation, associationId, courseYearId, type CatalogDocument, type Manifest, type YearAssociationInput } from "./domain.js";
import { encodeGeometry, readGeometry, type GeometryReference } from "./geometry.js";
import { getCatalogObjectStorage, objectReference, type CatalogObjectStorage, type ObjectReference } from "./objectStorage.js";
export type StoredDocument = Manifest & { original?: ObjectReference; geometry?: GeometryReference };
type Action = "validate" | "stage" | "publish" | "withdraw";
const targetState = { validate: "validated", stage: "staged", publish: "published" };
const requiredState = { validate: "collected", stage: "validated", publish: "staged" };
export async function collectDocument(doc: CatalogDocument, artifact?: Buffer, storage?: CatalogObjectStorage) {
  // Re-parse the supplied original: callers cannot substitute points/hash unrelated to it.
  const { points, artifactHash, ...metadata } = doc;
  const prepared = prepareDocument(metadata, artifact);
  if (artifactHash !== prepared.artifactHash || JSON.stringify(points) !== JSON.stringify(prepared.points)) throw new Error("artifact_integrity_failed");
  const stored: StoredDocument = { ...metadata };
  if (artifact && points) {
    const objects = storage ?? getCatalogObjectStorage(), geometry = encodeGeometry(points);
    stored.original = objectReference("originals", artifact); stored.geometry = geometry.reference;
    // Archive originals first; a DB failure may leave harmless immutable orphan objects.
    await objects.put(stored.original, artifact); await objects.put(stored.geometry, geometry.bytes);
  }
  const id = revisionId(stored);
  return getPrismaClient().$transaction(async tx => {
    await tx.raceCourse.upsert({ where: { id: doc.courseId }, create: { id: doc.courseId, distanceCategory: doc.distanceCategory }, update: {} });
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${doc.courseId} FOR UPDATE`;
    const course = await tx.raceCourse.findUniqueOrThrow({ where: { id: doc.courseId } });
    if (course.distanceCategory !== doc.distanceCategory) throw new Error("course_identity_mismatch");
    if (course.withdrawnAt) throw new Error("invalid_catalog_transition");
    return tx.raceCourseRevision.upsert({ where: { id }, update: {}, create: { id, courseId: doc.courseId, name: doc.name,
      distanceCategory: doc.distanceCategory, city: doc.city, searchText: normalizeSearch([doc.name, doc.city, ...doc.aliases].join(" ")),
      distanceM: doc.distanceM, startLatitude: doc.start?.latitude, startLongitude: doc.start?.longitude,
      summary: { start: doc.start, sourceUrl: doc.sourceUrl, attribution: doc.attribution ?? null, access: doc.access, hasGeometry: !!stored.geometry } as Prisma.InputJsonValue,
      document: stored as unknown as Prisma.InputJsonValue } });
  });
}
export async function transitionRevision(id: string, action: Action, storage?: CatalogObjectStorage) {
  return getPrismaClient().$transaction(async tx => {
    const initial = await tx.raceCourseRevision.findUniqueOrThrow({ where: { id } });
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${initial.courseId} FOR UPDATE`;
    const revision = await tx.raceCourseRevision.findUniqueOrThrow({ where: { id } });
    const course = await tx.raceCourse.findUniqueOrThrow({ where: { id: revision.courseId } });
    if (action === "withdraw") {
      await tx.raceCourseRevision.update({ where: { id }, data: { state: "withdrawn", withdrawnAt: new Date() } });
      const associations = await tx.raceCourseYearAssociation.findMany({ where: { revisionId: id }, select: { id: true } });
      await tx.raceCourseYear.updateMany({ where: { publishedAssociationId: { in: associations.map(a => a.id) } }, data: { publishedAssociationId: null } });
      await tx.raceCourseYearAssociation.updateMany({ where: { revisionId: id }, data: { state: "withdrawn", withdrawnAt: new Date() } }); return;
    }
    if (revision.withdrawnAt || course.withdrawnAt) throw new Error("invalid_catalog_transition");
    if (revision.state === targetState[action]) return;
    if (revision.state !== requiredState[action]) throw new Error("invalid_catalog_transition");
    const doc = revision.document as unknown as StoredDocument;
    if (revisionId(doc) !== id) throw new Error("revision_integrity_failed");
    if (doc.geometry) {
      const objects = storage ?? getCatalogObjectStorage(); await readGeometry(objects, doc.geometry);
      if (!doc.original) throw new Error("artifact_required"); await objects.read(doc.original);
    }
    if (action === "publish") assertPublishable(doc);
    await tx.raceCourseRevision.update({ where: { id }, data: { state: targetState[action], ...(action === "publish" ? { publishedAt: new Date() } : {}) } });
  }, { timeout: 30000 });
}
export async function associateYear(input: YearAssociationInput) {
  const value = prepareYearAssociation(input), id = associationId(value), yearId = courseYearId(value.courseId, value.year);
  return getPrismaClient().$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${value.courseId} FOR UPDATE`;
    const revision = await tx.raceCourseRevision.findFirstOrThrow({ where: { id: value.revisionId, courseId: value.courseId, withdrawnAt: null, course: { withdrawnAt: null } } });
    await tx.raceCourseYear.upsert({ where: { id: yearId }, create: { id: yearId, courseId: value.courseId, year: value.year }, update: {} });
    const year = await tx.raceCourseYear.findUniqueOrThrow({ where: { id: yearId } });
    if (year.withdrawnAt) throw new Error("invalid_catalog_transition");
    return tx.raceCourseYearAssociation.upsert({ where: { id }, update: {}, create: { id, courseId: revision.courseId, yearId, revisionId: revision.id, evidence: value.evidence } });
  });
}
export async function transitionYearAssociation(id: string, action: Action) {
  return getPrismaClient().$transaction(async tx => {
    const initial = await tx.raceCourseYearAssociation.findUniqueOrThrow({ where: { id } });
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${initial.courseId} FOR UPDATE`;
    const mapping = await tx.raceCourseYearAssociation.findUniqueOrThrow({ where: { id }, include: { year: { include: { course: true } }, revision: true } });
    if (action === "withdraw") {
      await tx.raceCourseYearAssociation.update({ where: { id }, data: { state: "withdrawn", withdrawnAt: new Date() } });
      await tx.raceCourseYear.updateMany({ where: { id: mapping.yearId, publishedAssociationId: id }, data: { publishedAssociationId: null } }); return;
    }
    if (mapping.withdrawnAt || mapping.year.withdrawnAt || mapping.year.course.withdrawnAt || mapping.revision.withdrawnAt) throw new Error("invalid_catalog_transition");
    if (mapping.state === targetState[action]) return;
    if (mapping.state !== requiredState[action]) throw new Error("invalid_catalog_transition");
    const value = prepareYearAssociation({ courseId: mapping.courseId, revisionId: mapping.revisionId, year: mapping.year.year, evidence: mapping.evidence });
    if (associationId(value) !== id) throw new Error("association_integrity_failed");
    if (action === "publish" && (!value.evidence.verified || mapping.revision.state !== "published")) throw new Error("edition_evidence_required");
    await tx.raceCourseYearAssociation.update({ where: { id }, data: { state: targetState[action], ...(action === "publish" ? { publishedAt: new Date() } : {}) } });
    if (action === "publish") await tx.raceCourseYear.update({ where: { id: mapping.yearId }, data: { publishedAssociationId: id } });
  });
}
export async function withdrawYear(id: string) {
  await getPrismaClient().$transaction(async tx => {
    const year = await tx.raceCourseYear.findUniqueOrThrow({ where: { id } });
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${year.courseId} FOR UPDATE`;
    await tx.raceCourseYear.update({ where: { id }, data: { withdrawnAt: new Date(), publishedAssociationId: null } });
    await tx.raceCourseYearAssociation.updateMany({ where: { yearId: id }, data: { state: "withdrawn", withdrawnAt: new Date() } });
  });
}
export async function withdrawCourse(id: string) {
  await getPrismaClient().$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${id} FOR UPDATE`;
    await tx.raceCourse.update({ where: { id }, data: { withdrawnAt: new Date() } });
    await tx.raceCourseYear.updateMany({ where: { courseId: id }, data: { withdrawnAt: new Date(), publishedAssociationId: null } });
    await tx.raceCourseYearAssociation.updateMany({ where: { courseId: id }, data: { state: "withdrawn", withdrawnAt: new Date() } });
    await tx.raceCourseRevision.updateMany({ where: { courseId: id }, data: { state: "withdrawn", withdrawnAt: new Date() } });
  });
}
