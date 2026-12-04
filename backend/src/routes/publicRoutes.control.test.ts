import assert from "node:assert/strict";
import test from "node:test";
import { Hono } from "hono";
import rewardsAdmin from "./rewardsAdmin.js";
import routes from "./routePlanning.js";
import { getPrismaClient } from "../services/prisma.js";
import { featureControlSummary, PUBLIC_ROUTES_FEATURE_CONTROL } from "../services/featureControls.js";
import type { AppEnv, AuthContext } from "../types/hono.js";

test("public catalog rollout is default-off and independent of route enrichment", async context => {
  const prisma = getPrismaClient();
  const originalUser = prisma.user.findUnique;
  const originalControl = prisma.featureControl.findUnique;
  const originalEnrichment = process.env.ROUTE_ENRICHMENT_ENABLED;
  const originalHybrid = process.env.ROUTE_HYBRID_ENABLED;
  let enabled: boolean | null = null;
  let controlReadFails = false;
  prisma.user.findUnique = (async () => ({ id: "public-route-control-test", calendarTimeZone: "UTC" })) as unknown as typeof prisma.user.findUnique;
  prisma.featureControl.findUnique = (async ({ where }: { where: { key: string } }) => {
    if (controlReadFails) throw new Error("Unavailable feature control fixture");
    return where.key === PUBLIC_ROUTES_FEATURE_CONTROL && enabled !== null ? { enabled } : null;
  }) as unknown as typeof prisma.featureControl.findUnique;
  const auth = { internalUserId: "public-route-control-test" } as AuthContext;
  const app = new Hono<AppEnv>();
  app.use("*", async (c, next) => { c.set("auth", auth); await next(); });
  app.route("/routes", routes);
  const discover = () => app.request("/routes/public-routes", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ start: { latitude: 47.67, longitude: -122.12 }, activityType: "running" }),
  });
  try {
    await context.test("missing row leaves catalog disabled even when generation and enrichment are enabled", async () => {
      process.env.ROUTE_ENRICHMENT_ENABLED = "true";
      process.env.ROUTE_HYBRID_ENABLED = "true";
      const capabilities = await (await app.request("/routes/capabilities")).json();
      assert.equal(capabilities.publicRoutesEnabled, false);
      assert.equal(capabilities.enrichmentEnabled, true);
      assert.equal(capabilities.hybridEnabled, true);
      const response = await discover();
      assert.equal(response.status, 404);
      assert.deepEqual(await response.json(), { code: "public_routes_disabled" });
    });
    await context.test("public rollout can be enabled independently while other controls remain off", async () => {
      enabled = true;
      process.env.ROUTE_ENRICHMENT_ENABLED = "false";
      process.env.ROUTE_HYBRID_ENABLED = "false";
      assert.deepEqual(await featureControlSummary(prisma), {
        paywallEnabled: false, rewardsCenterEnabled: false, publicRoutesEnabled: true,
      });
      const capabilities = await (await app.request("/routes/capabilities")).json();
      assert.equal(capabilities.publicRoutesEnabled, true);
      assert.equal(capabilities.enrichmentEnabled, false);
      assert.equal(capabilities.hybridEnabled, false);
    });
    await context.test("turning off the persisted control blocks subsequent discovery immediately", async () => {
      enabled = false;
      const response = await discover();
      assert.equal(response.status, 404);
      assert.deepEqual(await response.json(), { code: "public_routes_disabled" });
    });
    await context.test("a failed control read hides public routes without changing planner capabilities", async () => {
      process.env.ROUTE_HYBRID_ENABLED = "true";
      controlReadFails = true;
      const response = await app.request("/routes/capabilities");
      assert.equal(response.headers.get("Cache-Control"), "private, no-store");
      const capabilities = await response.json();
      assert.equal(capabilities.hybridEnabled, true);
      assert.equal(capabilities.publicRoutesEnabled, false);
      const discovery = await discover();
      assert.equal(discovery.status, 503);
      assert.deepEqual(await discovery.json(), { code: "public_routes_unavailable" });
      controlReadFails = false;
    });
    await context.test("unauthenticated clients cannot inspect capability or catalog", async () => {
      const unauthenticated = new Hono<AppEnv>();
      unauthenticated.use("*", async (c, next) => { c.set("auth", null); await next(); });
      unauthenticated.route("/routes", routes);
      assert.equal((await unauthenticated.request("/routes/capabilities")).status, 401);
      assert.equal((await unauthenticated.request("/routes/public-routes", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ start: { latitude: 47, longitude: -122 }, activityType: "walking" }),
      })).status, 401);
    });
  } finally {
    prisma.user.findUnique = originalUser;
    prisma.featureControl.findUnique = originalControl;
    if (originalEnrichment === undefined) delete process.env.ROUTE_ENRICHMENT_ENABLED;
    else process.env.ROUTE_ENRICHMENT_ENABLED = originalEnrichment;
    if (originalHybrid === undefined) delete process.env.ROUTE_HYBRID_ENABLED;
    else process.env.ROUTE_HYBRID_ENABLED = originalHybrid;
    await prisma.$disconnect();
  }
});


test("public route administration requires verified admin access, reason, and an atomic audit", async () => {
  const prisma = getPrismaClient();
  const originalEnvironment = { database: process.env.DATABASE_URL, admins: process.env.REWARDS_ADMIN_EMAILS };
  const originals = { user: prisma.user.findUnique, identity: prisma.authIdentity.findFirst,
    control: prisma.featureControl.findUnique, transaction: prisma.$transaction };
  process.env.DATABASE_URL = "postgresql://unused:unused@localhost:1/unused";
  process.env.REWARDS_ADMIN_EMAILS = "admin@example.test";
  let verified = false;
  let enabled = false;
  const audited: unknown[] = [];
  prisma.user.findUnique = (async () => ({ id: "catalog-admin", calendarTimeZone: "UTC", displayName: "Admin" })) as unknown as typeof prisma.user.findUnique;
  prisma.authIdentity.findFirst = (async () => verified ? { normalizedEmail: "admin@example.test" } : null) as unknown as typeof prisma.authIdentity.findFirst;
  prisma.featureControl.findUnique = (async ({ where }: { where: { key: string } }) =>
    where.key === PUBLIC_ROUTES_FEATURE_CONTROL ? { enabled } : null
  ) as unknown as typeof prisma.featureControl.findUnique;
  prisma.$transaction = (async (operation: (tx: unknown) => Promise<unknown>) => operation({
    featureControl: { upsert: async (args: { where: { key: string }; update: { enabled: boolean }; create: { enabled: boolean } }) => {
      assert.equal(args.where.key, PUBLIC_ROUTES_FEATURE_CONTROL);
      assert.equal(args.create.enabled, args.update.enabled);
      enabled = args.update.enabled;
      return { updatedAt: new Date("2026-12-03T00:00:00Z") };
    } },
    adminRewardAuditEvent: { create: async (args: { data: unknown }) => { audited.push(args.data); return args.data; } },
  })) as unknown as typeof prisma.$transaction;
  const app = new Hono<AppEnv>();
  app.use("*", async (c, next) => { c.set("auth", { internalUserId: "catalog-admin" } as AuthContext); await next(); });
  app.route("/admin", rewardsAdmin);
  const update = (body: unknown) => app.request("/admin/feature-controls/public-routes", {
    method: "PUT", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
  });
  try {
    assert.equal((await update({ enabled: true, reason: "Regional rollout" })).status, 403);
    assert.equal(enabled, false);
    verified = true;
    assert.equal((await update({ enabled: true })).status, 400);
    assert.equal(audited.length, 0);
    const response = await update({ enabled: true, reason: "Regional rollout" });
    assert.equal(response.status, 200);
    assert.equal((await response.json()).publicRoutesEnabled, true);
    assert.deepEqual(audited, [{ actorUserId: "catalog-admin", action: "feature_control_updated", targetType: "feature_control",
      targetId: PUBLIC_ROUTES_FEATURE_CONTROL, reason: "Regional rollout", metadata: { enabled: true } }]);
  } finally {
    prisma.user.findUnique = originals.user;
    prisma.authIdentity.findFirst = originals.identity;
    prisma.featureControl.findUnique = originals.control;
    prisma.$transaction = originals.transaction;
    if (originalEnvironment.database === undefined) delete process.env.DATABASE_URL; else process.env.DATABASE_URL = originalEnvironment.database;
    if (originalEnvironment.admins === undefined) delete process.env.REWARDS_ADMIN_EMAILS; else process.env.REWARDS_ADMIN_EMAILS = originalEnvironment.admins;
    await prisma.$disconnect();
  }
});
