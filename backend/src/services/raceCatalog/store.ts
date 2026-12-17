import { Prisma } from "@prisma/client";
import { getPrismaClient } from "../prisma.js";
import { assertPublishable, normalizeSearch, revisionId, type CatalogDocument } from "./domain.js";
export async function collectDocument(doc: CatalogDocument) {
  const id = revisionId(doc);
  return getPrismaClient().$transaction(async tx => {
    await tx.raceCourse.upsert({ where: { id: doc.courseId }, create: { id: doc.courseId }, update: {} });
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${doc.courseId} FOR UPDATE`;
    const existingEdition = await tx.raceCourseRevision.findFirst({ where: { courseId: doc.courseId }, select: { year: true, distanceCategory: true } });
    if (existingEdition && (existingEdition.year !== doc.year || existingEdition.distanceCategory !== doc.distanceCategory)) throw new Error("course_identity_mismatch");
    return tx.raceCourseRevision.upsert({ where: { id }, update: {}, create: { id, courseId: doc.courseId, name: doc.name, year: doc.year,
      distanceCategory: doc.distanceCategory, city: doc.city, searchText: normalizeSearch([doc.name, doc.city, ...doc.aliases, doc.year].join(" ")),
      distanceM: doc.distanceM, startLatitude: doc.start?.latitude, startLongitude: doc.start?.longitude,
      summary: { start: doc.start, sourceUrl: doc.sourceUrl, attribution: doc.attribution ?? null, access: doc.access } as Prisma.InputJsonValue,
      artifactHash: doc.artifactHash, document: doc as unknown as Prisma.InputJsonValue } });
  });
}
export async function transitionRevision(id: string, action: "validate" | "stage" | "publish" | "withdraw") {
  return getPrismaClient().$transaction(async tx => {
    const initial = await tx.raceCourseRevision.findUniqueOrThrow({ where: { id } });
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${initial.courseId} FOR UPDATE`;
    const revision = await tx.raceCourseRevision.findUniqueOrThrow({ where: { id } });
    const course = await tx.raceCourse.findUniqueOrThrow({ where: { id: revision.courseId } });
    if (action === "withdraw") {
      await tx.raceCourseRevision.update({ where: { id }, data: { state: "withdrawn", withdrawnAt: new Date() } });
      if (course.publishedRevisionId === id) await tx.raceCourse.update({ where: { id: course.id }, data: { publishedRevisionId: null } }); return;
    }
    const target = { validate: "validated", stage: "staged", publish: "published" }[action];
    if (revision.state === target) return;
    const required = { validate: "collected", stage: "validated", publish: "staged" }[action];
    if (revision.state !== required || revision.withdrawnAt || course.withdrawnAt) throw new Error("invalid_catalog_transition");
    const doc = revision.document as unknown as CatalogDocument;
    if (revisionId(doc) !== id) throw new Error("revision_integrity_failed");
    if (action === "publish") assertPublishable(doc);
    await tx.raceCourseRevision.update({ where: { id }, data: { state: target, ...(action === "publish" ? { publishedAt: new Date() } : {}) } });
    if (action === "publish") await tx.raceCourse.update({ where: { id: course.id }, data: { publishedRevisionId: id } });
  });
}
export async function withdrawCourse(id: string) {
  await getPrismaClient().$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${id} FOR UPDATE`;
    await tx.raceCourse.update({ where: { id }, data: { withdrawnAt: new Date(), publishedRevisionId: null } });
    await tx.raceCourseRevision.updateMany({ where: { courseId: id }, data: { state: "withdrawn", withdrawnAt: new Date() } });
  });
}
