import { Hono } from "hono";
import { bodyLimit } from "hono/body-limit";
import { z } from "zod";
import type { AppEnv } from "../types/hono.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { getPrismaClient } from "../services/prisma.js";
import { findRoutes, findSchema, raceSummary } from "../services/routeFinder.js";
import type { CatalogDocument } from "../services/raceCatalog/domain.js";
const router = new Hono<AppEnv>();
for (const path of ["/find", "/race-courses/*"]) {
  router.use(path, async (c, next) => { c.header("Cache-Control", "private, no-store"); await next(); });
  router.use(path, bodyLimit({ maxSize: 8192 }));
}
function event(operation: "find" | "detail" | "bookmark", result: "success" | "invalid" | "not_found" | "failure") {
  console.info(JSON.stringify({ event: "route_finder_result", schema_version: 1, operation, result }));
}
router.onError((error, c) => { console.error(JSON.stringify({ operation: "route_finder", category: error instanceof z.ZodError ? "validation" : "persistence_or_internal", ...(typeof (error as any).code === "string" && /^P[0-9]{4}$/.test((error as any).code) ? { code: (error as any).code } : {}) })); event(c.req.method === "POST" ? "find" : c.req.method === "GET" ? "detail" : "bookmark", "failure"); return c.json({ error: "Routes are temporarily unavailable." }, 503); });
router.post("/find", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  if (!process.env.DATABASE_URL) return c.json({ error: "Database unavailable." }, 503);
  const parsed = findSchema.safeParse(await c.req.json().catch(() => null));
  if (!parsed.success) { event("find", "invalid"); return c.json({ error: "Invalid finder request." }, 400); }
  try { const result = await findRoutes(user.id, parsed.data); event("find", "success"); return c.json(result); }
  catch (error) { if (error instanceof Error && error.message === "invalid_cursor") { event("find", "invalid"); return c.json({ error: "Invalid or expired cursor. Restart the search." }, 400); } throw error; }
});
router.get("/race-courses/:id", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  const course = await getPrismaClient().raceCourse.findFirst({ where: { id: c.req.param("id"), withdrawnAt: null }, select: { publishedRevisionId: true } });
  const id = c.req.query("revisionId") ?? course?.publishedRevisionId;
  const revision = id && course ? await getPrismaClient().raceCourseRevision.findFirst({ where: { id, courseId: c.req.param("id"), state: "published", withdrawnAt: null, course: { withdrawnAt: null } }, include: { course: { select: { bookmarks: { where: { userId: user.id, revision: { state: "published", withdrawnAt: null } }, select: { revisionId: true } } } } } }) : null;
  if (!revision) { event("detail", "not_found"); return c.json({ error: "Race course not found." }, 404); }
  const doc = revision.document as unknown as CatalogDocument;
  event("detail", "success"); return c.json({ ...raceSummary(revision, revision.course.bookmarks.length > 0), ...(doc.points ? { points: doc.points } : {}) });
});
router.put("/race-courses/:id/bookmark", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  const parsed = z.object({ revisionId: z.string().min(1).max(150) }).strict().safeParse(await c.req.json().catch(() => null));
  if (!parsed.success) { event("bookmark", "invalid"); return c.json({ error: "A revisionId is required." }, 400); }
  const saved = await getPrismaClient().$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM "RaceCourse" WHERE id=${c.req.param("id")} FOR UPDATE`;
    const revision = await tx.raceCourseRevision.findFirst({ where: { id: parsed.data.revisionId, courseId: c.req.param("id"), state: "published", withdrawnAt: null, course: { withdrawnAt: null } }, select: { id: true } });
    if (!revision) return false;
    await tx.raceCourseBookmark.upsert({ where: { userId_courseId: { userId: user.id, courseId: c.req.param("id") } }, create: { userId: user.id, courseId: c.req.param("id"), revisionId: revision.id }, update: { revisionId: revision.id } }); return true;
  });
  event("bookmark", saved ? "success" : "not_found"); return saved ? c.json({ ok: true }) : c.json({ error: "Race course not found." }, 404);
});
router.delete("/race-courses/:id/bookmark", async c => {
  const user = await getAuthenticatedAppUser(c); if (!user) return c.json({ error: "Authentication is required." }, 401);
  await getPrismaClient().raceCourseBookmark.deleteMany({ where: { userId: user.id, courseId: c.req.param("id") } });
  event("bookmark", "success"); return c.json({ ok: true });
});
export default router;
