import { Hono } from "hono";
import { timingSafeEqual } from "node:crypto";
import { z } from "zod";
import type { PrismaClient } from "@prisma/client";
import type { AppEnv } from "../../types/hono.js";
import activities from "../../routes/activities.js";
import { GarminImportError, importGarminPush } from "./activityImport.js";

export function createGarminActivityLocalApp(prisma: PrismaClient, token: string, userId: string, providerUserId: string) {
  const app = new Hono<AppEnv>();
  app.use("*", async (c, next) => {
    c.header("Cache-Control", "no-store");
    c.header("Referrer-Policy", "no-referrer");
    const supplied = Buffer.from(c.req.header("Authorization") ?? "");
    const expected = Buffer.from(`Bearer ${token}`);
    if (c.req.header("Origin") || supplied.length !== expected.length || !timingSafeEqual(supplied, expected)) return c.json({ error: "Local fixture authentication required." }, 401);
    if (Number(c.req.header("Content-Length") ?? 0) > 1024 * 1024) return c.json({ error: "Fixture too large." }, 413);
    c.set("auth", { subject: userId, authenticationKind: "plainstride", provider: "plainstride", providerSubject: userId,
      internalUserId: userId, sessionId: null, email: null, emails: [], emailVerified: false, name: null, picture: null, phoneNumber: null, phoneNumbers: [] });
    await next();
  });
  app.post("/garmin-local/import", async c => {
    try {
      const raw = await c.req.text();
      if (Buffer.byteLength(raw) > 1024 * 1024) return c.json({ error: "Fixture too large." }, 413);
      const results = await importGarminPush(prisma, userId, providerUserId, JSON.parse(raw));
      for (const result of results) console.info("garmin_import_result", { schema_version: 1, result: result.status });
      return c.json({ results });
    } catch (error) {
      const category = error instanceof GarminImportError ? error.category : error instanceof z.ZodError || error instanceof SyntaxError ? "invalid_payload" : "persistence_failed";
      console.warn("garmin_import_result", { schema_version: 1, operation: "local_activity_import", result: category });
      return c.json({ error: category }, category === "persistence_failed" ? 500 : 400);
    }
  });
  app.use("/v1/activities/*", async (c, next) => {
    if (c.req.method !== "GET" && c.req.path !== "/v1/activities/cached-changes") return c.json({ error: "Read-only local activity fixture." }, 405);
    await next();
  });
  app.route("/v1/activities", activities);
  return app;
}
