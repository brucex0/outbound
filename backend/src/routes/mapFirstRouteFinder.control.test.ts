import assert from "node:assert/strict";
import test from "node:test";
import { Hono } from "hono";
import rewardsAdmin from "./rewardsAdmin.js";
import routes from "./routePlanning.js";
import { getPrismaClient } from "../services/prisma.js";
import { MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL, PUBLIC_ROUTES_FEATURE_CONTROL } from "../services/featureControls.js";
import type { AppEnv, AuthContext } from "../types/hono.js";

test("map-first route finder uses independent default-off global and exact account preview controls", async context => {
  const prisma = getPrismaClient();
  const originalUser = prisma.user.findUnique;
  const originalControl = prisma.featureControl.findUnique;
  const variables = ["MAP_FIRST_ROUTE_FINDER_PREVIEW_USER_IDS", "PUBLIC_ROUTE_PREVIEW_USER_IDS", "ROUTE_HYBRID_ENABLED", "ROUTE_ENRICHMENT_ENABLED"];
  const environment = variables.map(key => [key, process.env[key]] as const);
  for (const key of variables) delete process.env[key];
  process.env.ROUTE_HYBRID_ENABLED = "true";
  process.env.ROUTE_ENRICHMENT_ENABLED = "true";
  const controls = new Map<string, boolean>();
  const failing = new Set<string>();
  const reads: string[] = [];
  prisma.user.findUnique = (async ({ where }: { where: { id: string } }) => ({ id: where.id, calendarTimeZone: "UTC" })) as unknown as typeof prisma.user.findUnique;
  prisma.featureControl.findUnique = (async ({ where }: { where: { key: string } }) => {
    reads.push(where.key);
    if (failing.has(where.key)) throw new Error("Synthetic control lookup failure");
    return controls.has(where.key) ? { enabled: controls.get(where.key) } : null;
  }) as unknown as typeof prisma.featureControl.findUnique;
  const auth = { internalUserId: "map-first-preview" } as AuthContext;
  const app = new Hono<AppEnv>();
  app.use("*", async (c, next) => { c.set("auth", auth); await next(); });
  app.route("/v1/routes", routes);
  const capabilities = async () => {
    const response = await app.request("/v1/routes/capabilities");
    assert.equal(response.status, 200);
    assert.equal(response.headers.get("Cache-Control"), "private, no-store");
    const value = await response.json();
    assert.equal(value.hybridEnabled, true);
    assert.equal(value.enrichmentEnabled, true);
    return value;
  };
  try {
    await context.test("missing and false rows keep map-first off independently of public routes", async () => {
      assert.equal((await capabilities()).mapFirstRouteFinderEnabled, false);
      controls.set(PUBLIC_ROUTES_FEATURE_CONTROL, true);
      controls.set(MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL, false);
      const result = await capabilities();
      assert.equal(result.mapFirstRouteFinderEnabled, false);
      assert.equal(result.publicRoutesEnabled, true);
    });
    await context.test("on and subsequent off apply without changing public rollout", async () => {
      controls.set(MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL, true);
      controls.set(PUBLIC_ROUTES_FEATURE_CONTROL, false);
      let result = await capabilities();
      assert.equal(result.mapFirstRouteFinderEnabled, true);
      assert.equal(result.publicRoutesEnabled, false);
      controls.set(MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL, false);
      result = await capabilities();
      assert.equal(result.mapFirstRouteFinderEnabled, false);
    });
    await context.test("each lookup failure fails closed without discarding the other capability", async () => {
      controls.set(MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL, true);
      controls.set(PUBLIC_ROUTES_FEATURE_CONTROL, true);
      failing.add(MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL);
      let result = await capabilities();
      assert.equal(result.mapFirstRouteFinderEnabled, false);
      assert.equal(result.publicRoutesEnabled, true);
      failing.clear();
      failing.add(PUBLIC_ROUTES_FEATURE_CONTROL);
      result = await capabilities();
      assert.equal(result.mapFirstRouteFinderEnabled, true);
      assert.equal(result.publicRoutesEnabled, false);
      failing.add(MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL);
      result = await capabilities();
      assert.equal(result.mapFirstRouteFinderEnabled, false);
      assert.equal(result.publicRoutesEnabled, false);
      failing.clear();
      controls.clear();
    });
    await context.test("preview matches exact authenticated internal ID only and does not grant Public routes", async () => {
      process.env.MAP_FIRST_ROUTE_FINDER_PREVIEW_USER_IDS = " , map-first-preview, ,other-id,map-first-preview , ";
      let result = await capabilities();
      assert.equal(result.mapFirstRouteFinderEnabled, true);
      assert.equal(result.publicRoutesEnabled, false);
      for (const id of ["map-first-preview-2", "MAP-FIRST-PREVIEW", "other-account"]) {
        auth.internalUserId = id;
        assert.equal((await capabilities()).mapFirstRouteFinderEnabled, false);
      }
      auth.internalUserId = "map-first-preview";
      for (const setting of ["", " , , ", "*", "prefix-map-first-preview"]) {
        process.env.MAP_FIRST_ROUTE_FINDER_PREVIEW_USER_IDS = setting;
        assert.equal((await capabilities()).mapFirstRouteFinderEnabled, false);
      }
      process.env.PUBLIC_ROUTE_PREVIEW_USER_IDS = "map-first-preview";
      result = await capabilities();
      assert.equal(result.mapFirstRouteFinderEnabled, false);
      assert.equal(result.publicRoutesEnabled, true);
      delete process.env.PUBLIC_ROUTE_PREVIEW_USER_IDS;
    });
    await context.test("preview bypasses only its own failed global lookup and removal revokes preview", async () => {
      process.env.MAP_FIRST_ROUTE_FINDER_PREVIEW_USER_IDS = "map-first-preview";
      failing.add(MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL);
      reads.length = 0;
      assert.equal((await capabilities()).mapFirstRouteFinderEnabled, true);
      assert.equal(reads.includes(MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL), false);
      delete process.env.MAP_FIRST_ROUTE_FINDER_PREVIEW_USER_IDS;
      assert.equal((await capabilities()).mapFirstRouteFinderEnabled, false);
    });
    await context.test("unauthenticated capability requests reject preview access before control lookup", async () => {
      const unauthenticated = new Hono<AppEnv>();
      unauthenticated.use("*", async (c, next) => { c.set("auth", null); await next(); });
      unauthenticated.route("/v1/routes", routes);
      reads.length = 0;
      process.env.MAP_FIRST_ROUTE_FINDER_PREVIEW_USER_IDS = "map-first-preview";
      assert.equal((await unauthenticated.request("/v1/routes/capabilities")).status, 401);
      assert.deepEqual(reads, []);
    });
  } finally {
    prisma.user.findUnique = originalUser;
    prisma.featureControl.findUnique = originalControl;
    for (const [key, value] of environment) {
      if (value === undefined) delete process.env[key]; else process.env[key] = value;
    }
    await prisma.$disconnect();
  }
});

test("map-first administration preserves verified-admin, validation, independent summary, and audit contracts", async () => {
  const prisma = getPrismaClient();
  const keys = ["DATABASE_URL", "REWARDS_ADMIN_EMAILS", "MAP_FIRST_ROUTE_FINDER_PREVIEW_USER_IDS"];
  const environment = keys.map(key => [key, process.env[key]] as const);
  const originals = { user: prisma.user.findUnique, identity: prisma.authIdentity.findFirst,
    control: prisma.featureControl.findUnique, transaction: prisma.$transaction };
  process.env.DATABASE_URL = "postgresql://unused:unused@localhost:1/unused";
  process.env.REWARDS_ADMIN_EMAILS = "admin@example.test";
  process.env.MAP_FIRST_ROUTE_FINDER_PREVIEW_USER_IDS = "map-first-admin";
  let verified = false;
  let enabled: boolean | null = null;
  const audited: unknown[] = [];
  prisma.user.findUnique = (async () => ({ id: "map-first-admin", calendarTimeZone: "UTC", displayName: "Admin" })) as unknown as typeof prisma.user.findUnique;
  prisma.authIdentity.findFirst = (async () => verified ? { normalizedEmail: "admin@example.test" } : null) as unknown as typeof prisma.authIdentity.findFirst;
  prisma.featureControl.findUnique = (async ({ where }: { where: { key: string } }) => {
    if (where.key === PUBLIC_ROUTES_FEATURE_CONTROL) return { enabled: true };
    return where.key === MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL && enabled !== null ? { enabled } : null;
  }) as unknown as typeof prisma.featureControl.findUnique;
  prisma.$transaction = (async (operation: (tx: unknown) => Promise<unknown>) => operation({
    featureControl: { upsert: async (args: { where: { key: string }; update: { enabled: boolean }; create: { enabled: boolean } }) => {
      assert.equal(args.where.key, MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL);
      assert.equal(args.create.enabled, args.update.enabled);
      enabled = args.update.enabled;
      return { updatedAt: new Date("2026-12-03T00:00:00Z") };
    } },
    adminRewardAuditEvent: { create: async (args: { data: unknown }) => { audited.push(args.data); return args.data; } },
  })) as unknown as typeof prisma.$transaction;
  const app = new Hono<AppEnv>();
  let signedIn = true;
  app.use("*", async (c, next) => { c.set("auth", signedIn ? { internalUserId: "map-first-admin" } as AuthContext : null); await next(); });
  app.route("/v1/admin/rewards", rewardsAdmin);
  const update = (body: unknown) => app.request("/v1/admin/rewards/feature-controls/map-first-route-finder", {
    method: "PUT", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
  });
  const summary = () => app.request("/v1/admin/rewards/feature-controls");
  try {
    signedIn = false;
    assert.equal((await summary()).status, 401);
    assert.equal((await update({ enabled: true, reason: "Synthetic rollout" })).status, 401);
    signedIn = true;
    assert.equal((await summary()).status, 403);
    assert.equal((await update({ enabled: true, reason: "Synthetic rollout" })).status, 403);
    verified = true;
    assert.deepEqual(await (await summary()).json(), {
      paywallEnabled: false, rewardsCenterEnabled: false, publicRoutesEnabled: true, mapFirstRouteFinderEnabled: false,
    });
    for (const body of [{ enabled: true }, { enabled: true, reason: " " }, { enabled: "true", reason: "Synthetic rollout" }, { enabled: true, reason: "Synthetic rollout", userId: "other" }]) {
      assert.equal((await update(body)).status, 400);
    }
    assert.equal(audited.length, 0);
    for (const value of [true, false]) {
      const response = await update({ enabled: value, reason: "Synthetic rollout" });
      assert.equal(response.status, 200);
      const result = await response.json();
      assert.equal(result.mapFirstRouteFinderEnabled, value);
      assert.equal(result.publicRoutesEnabled, true);
      assert.equal((await (await summary()).json()).mapFirstRouteFinderEnabled, value);
    }
    assert.deepEqual(audited, [true, false].map(value => ({ actorUserId: "map-first-admin", action: "feature_control_updated", targetType: "feature_control",
      targetId: MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL, reason: "Synthetic rollout", metadata: { enabled: value } })));
    const telemetry = await app.request("/v1/admin/rewards/telemetry", {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ event: "mutation_result", operation: "map_first_route_finder_control_update", result: "success" }),
    });
    assert.equal(telemetry.status, 204);
  } finally {
    prisma.user.findUnique = originals.user;
    prisma.authIdentity.findFirst = originals.identity;
    prisma.featureControl.findUnique = originals.control;
    prisma.$transaction = originals.transaction;
    for (const [key, value] of environment) {
      if (value === undefined) delete process.env[key]; else process.env[key] = value;
    }
    await prisma.$disconnect();
  }
});
