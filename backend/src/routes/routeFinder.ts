import { Hono } from "hono";
import { bodyLimit } from "hono/body-limit";
import { z } from "zod";
import type { AppEnv } from "../types/hono.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { getPrismaClient } from "../services/prisma.js";
import { findRoutes, findSchema, raceSummary } from "../services/routeFinder.js";
import type { StoredDocument } from "../services/raceCatalog/store.js";
import { revisionId } from "../services/raceCatalog/domain.js";
import { readGeometry } from "../services/raceCatalog/geometry.js";
import { getCatalogObjectStorage, type CatalogObjectStorage } from "../services/raceCatalog/objectStorage.js";
const validAssociation = { state: "published", withdrawnAt: null, revision: { state: "published", withdrawnAt: null } } as const;
export function createRouteFinderRouter(objects: () => CatalogObjectStorage = getCatalogObjectStorage) {
const router = new Hono<AppEnv>();
for (const path of ["/find", "/race-courses/*"]) {
  router.use(path, async (c, next) => { c.header("Cache-Control", "private, no-store"); await next(); });
  router.use(path, bodyLimit({ maxSize: 8192 }));
}
function event(operation: "find" | "detail" | "bookmark", result: "success" | "invalid" | "not_found" | "failure") {
  console.info(JSON.stringify({ event: "route_finder_result", schema_version: 1, operation, result }));
}
const safeFailures = new Set(["revision_integrity_failed", "object_read_timeout", "object_missing", "object_read_failed", "geometry_decode_failed", "object_reference_invalid", "object_integrity_failed", "object_too_large", "geometry_codec_unsupported", "geometry_point_limit", "geometry_integrity_failed", "catalog_storage_not_configured", "local_catalog_storage_forbidden"]);
router.onError((error, c) => { console.error(JSON.stringify({ operation: "route_finder", category: safeFailures.has(error.message) ? error.message : error instanceof z.ZodError ? "validation" : "persistence_or_internal", ...(typeof (error as any).code === "string" && /^(P[0-9]{4}|ENOENT|Z_DATA_ERROR|Z_BUF_ERROR)$/.test((error as any).code) ? { code: (error as any).code } : {}) })); event(c.req.method === "POST" ? "find" : c.req.method === "GET" ? "detail" : "bookmark", "failure"); return c.json({ error: "Routes are temporarily unavailable." }, 503); });
router.post("/find", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  if (!process.env.DATABASE_URL) { console.error(JSON.stringify({ operation: "route_finder", category: "database_not_configured" })); return c.json({ error: "Database unavailable." }, 503); }
  const parsed = findSchema.safeParse(await c.req.json().catch(() => null));
  if (!parsed.success) { event("find", "invalid"); return c.json({ error: "Invalid finder request." }, 400); }
  try { const result = await findRoutes(user.id, parsed.data); event("find", "success"); return c.json(result); }
  catch (error) { if (error instanceof Error && error.message === "invalid_cursor") { event("find", "invalid"); return c.json({ error: "Invalid or expired cursor. Restart the search." }, 400); } throw error; }
});
router.get("/race-courses/:id", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  // Hold the same course lock used by withdrawal until object decoding and response construction.
  const detail = await getPrismaClient().$transaction(async tx => {
    const initial = await tx.raceCourseYear.findUnique({ where: { id: c.req.param("id") }, select: { courseId: true } });
    if (!initial) return null;
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${initial.courseId} FOR SHARE`;
    const year = await tx.raceCourseYear.findFirst({ where: { id: c.req.param("id"), withdrawnAt: null, course: { withdrawnAt: null } }, include: { bookmarks: { where: { userId: user.id, association: validAssociation }, select: { revisionId: true } } } });
    if (!year) return null;
    const requested = c.req.query("revisionId");
    const mapping = await tx.raceCourseYearAssociation.findFirst({ where: { yearId: year.id, ...validAssociation, ...(requested ? { revisionId: requested } : { id: year.publishedAssociationId ?? "" }) }, include: { revision: true }, orderBy: { id: "asc" } });
    if (!mapping) return null;
    const doc = mapping.revision.document as unknown as StoredDocument;
    if (revisionId(doc) !== mapping.revision.id) throw new Error("revision_integrity_failed");
    const points = doc.geometry ? await readGeometry(objects(), doc.geometry) : undefined;
    return { ...raceSummary(mapping.revision, year, year.bookmarks.length > 0), ...(points ? { points } : {}) };
  }, { timeout: 30000 });
  if (!detail) { event("detail", "not_found"); return c.json({ error: "Race course not found." }, 404); }
  event("detail", "success"); return c.json(detail);
});
router.put("/race-courses/:id/bookmark", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  const parsed = z.object({ revisionId: z.string().min(1).max(150) }).strict().safeParse(await c.req.json().catch(() => null));
  if (!parsed.success) { event("bookmark", "invalid"); return c.json({ error: "A revisionId is required." }, 400); }
  const saved = await getPrismaClient().$transaction(async tx => {
    const initial = await tx.raceCourseYear.findUnique({ where: { id: c.req.param("id") }, select: { courseId: true } });
    if (!initial) return false;
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${initial.courseId} FOR UPDATE`;
    // Repeating PUT must retain the exact valid applicability pin, even when another
    // association for this same revision has since been published with a lower ID.
    const existing = await tx.raceCourseBookmark.findFirst({ where: { userId: user.id, yearId: c.req.param("id"), revisionId: parsed.data.revisionId,
      association: validAssociation, year: { withdrawnAt: null, course: { withdrawnAt: null } } }, select: { associationId: true } });
    if (existing) return true;
    const mapping = await tx.raceCourseYearAssociation.findFirst({ where: { yearId: c.req.param("id"), revisionId: parsed.data.revisionId, ...validAssociation, year: { withdrawnAt: null, course: { withdrawnAt: null } } }, orderBy: { id: "asc" } });
    if (!mapping) return false;
    await tx.raceCourseBookmark.upsert({ where: { userId_yearId: { userId: user.id, yearId: mapping.yearId } }, create: { userId: user.id, yearId: mapping.yearId, revisionId: mapping.revisionId, associationId: mapping.id }, update: { revisionId: mapping.revisionId, associationId: mapping.id } }); return true;
  });
  event("bookmark", saved ? "success" : "not_found"); return saved ? c.json({ ok: true }) : c.json({ error: "Race course not found." }, 404);
});
router.delete("/race-courses/:id/bookmark", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  await getPrismaClient().raceCourseBookmark.deleteMany({ where: { userId: user.id, yearId: c.req.param("id") } });
  event("bookmark", "success"); return c.json({ ok: true });
});
return router;
}
export default createRouteFinderRouter();
