import assert from "node:assert/strict";
import test from "node:test";
import { Hono } from "hono";
import social from "./social.js";
import { getPrismaClient } from "../services/prisma.js";
import { encodeActivityRoute } from "../services/activityRouteCodec.js";
import type { AppEnv, AuthContext } from "../types/hono.js";

test("Connections masking pause is reversible without rewriting saved preferences", async (context) => {
  const originalURL = process.env.DATABASE_URL;
  const originalSetting = process.env.SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED;
  process.env.DATABASE_URL = "postgresql://unused:unused@localhost:1/unused";
  delete process.env.SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED;
  const prisma = getPrismaClient();
  const restore: Array<() => void> = [];
  const stub = (object: any, key: string, value: any) => {
    const original = object[key];
    restore.push(() => { object[key] = original; });
    object[key] = value;
  };
  const person = { id: "owner", username: "owner", displayName: "Owner", avatarUrl: null, calendarTimeZone: "UTC" };
  const photo = { id: "photo", clientPhotoId: "photo-client", takenAt: new Date(), paceAtShot: null,
    hrAtShot: null, distAtShot: null, lat: 0.001, lng: 0, captureContext: null };
  const post = { id: "post", userId: "owner", visibility: "connections", hideRouteEndpoints: true,
    user: person, reactions: [], comments: [], _count: { comments: 0 },
    activity: { id: "activity", clientActivityId: null, startedAt: new Date(), clientData: {},
      routeBlob: encodeActivityRoute(Array.from({ length: 10 }, (_, i) => ({ latitude: i * 0.001,
        longitude: 0, timestamp: new Date(1_700_000_000_000 + i * 1000).toISOString() }))),
      photos: [photo], _count: { photos: 1 } } };
  let writes = 0;
  let connected = true;
  stub(prisma.user, "findUnique", async (args: any) => ({ ...person, id: args.where.id }));
  stub(prisma.connection, "findMany", async () => connected ? [{ requesterId: "viewer", addresseeId: "owner" }] : []);
  stub(prisma.socialBlock, "findMany", async () => []);
  stub(prisma.post, "findMany", async () => [post]);
  stub(prisma.post, "findUnique", async () => post);
  stub(prisma.post, "findFirst", async (args: any) => {
    if (args.where.OR && !connected) return null;
    return post;
  });
  stub(prisma.post, "update", async (args: any) => { writes++; Object.assign(post, args.data); return post; });
  stub(prisma.activityEventParticipant, "findUnique", async () => null);
  const auth = { subject: "viewer", authenticationKind: "plainstride", internalUserId: "viewer" } as AuthContext;
  const app = new Hono<AppEnv>();
  app.use("*", async (c, next) => { c.set("auth", auth); await next(); });
  app.route("/social", social);
  const feed = async (path = "/social/posts") => {
    const response = await app.request(path);
    assert.equal(response.status, 200);
    return (await response.json()).posts[0];
  };
  const patch = async () => {
    auth.internalUserId = "owner";
    try {
      return await app.request("/social/posts/post/map-visibility", { method: "PATCH",
        headers: { "Content-Type": "application/json" }, body: JSON.stringify({ hideRouteEndpoints: false }) });
    } finally { auth.internalUserId = "viewer"; }
  };
  try {
    await context.test("feed/profile/full photo metadata restore endpoints and pins; capability omitted", async () => {
      for (const path of ["/social/posts", "/social/posts?userId=owner"]) {
        const result = await feed(path);
        assert.equal(result.hideRouteEndpoints, undefined);
        assert.equal(result.activity.route.bounds.south, 0);
        assert.equal(result.activity.route.bounds.north, 0.009);
        assert.equal(result.activity.photos[0].latitude, photo.lat);
      }
      const photos = await app.request("/social/posts/post/photos");
      assert.equal((await photos.json()).photos[0].latitude, photo.lat);
      assert.equal(post.hideRouteEndpoints, true);
    });
    await context.test("stale preference mutations fail before writing, including share/upsert", async () => {
      assert.equal((await patch()).status, 409);
      const share = await app.request("/social/activity-shares", { method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ activityId: "activity", hideRouteEndpoints: false }) });
      assert.equal(share.status, 409);
      assert.equal(writes, 0);
      assert.equal(post.hideRouteEndpoints, true);
    });
    await context.test("re-enable immediately reapplies saved masking and permits edits", async () => {
      process.env.SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED = "true";
      const result = await feed();
      assert.equal(result.hideRouteEndpoints, true);
      assert.ok(result.activity.route.bounds.south > 0);
      assert.ok(result.activity.route.bounds.north < 0.009);
      assert.equal(result.activity.photos[0].latitude, null);
      assert.equal((await patch()).status, 200);
      assert.equal(post.hideRouteEndpoints, false);
      assert.equal(writes, 1);
    });
    await context.test("public posts retain protection and capability while Connections are paused", async () => {
      delete process.env.SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED;
      post.visibility = "public";
      post.hideRouteEndpoints = true;
      const result = await feed();
      assert.equal(result.hideRouteEndpoints, true);
      assert.ok(result.activity.route.bounds.south > 0);
      assert.equal(result.activity.photos[0].latitude, null);
      const photos = await app.request("/social/posts/post/photos");
      assert.equal((await photos.json()).photos[0].latitude, null);
      assert.equal((await patch()).status, 200);
    });
    await context.test("short loops restore their map while paused", async () => {
      const originalRoute = post.activity.routeBlob;
      post.activity.routeBlob = encodeActivityRoute([0, 0.0005, 0.001, 0].map((latitude, i) => ({
        latitude, longitude: 0, timestamp: new Date(1_700_000_000_000 + i * 1000).toISOString(),
      })));
      post.visibility = "connections";
      post.hideRouteEndpoints = true;
      assert.ok((await feed()).activity.route);
      process.env.SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED = "true";
      assert.equal((await feed()).activity.route, null);
      delete process.env.SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED;
      post.activity.routeBlob = originalRoute;
    });
    await context.test("event pins require explicit sharing and connection/self result access", async () => {
      let sharedPosts: any[] = [post];
      let participantID = "owner";
      stub(prisma.activityEvent, "findFirst", async () => ({
        id: "event", status: "completed", creatorId: "viewer", invitations: [],
        participants: [{ userId: participantID, user: { ...person, id: participantID }, status: "going",
          startedAt: new Date(), outcome: "recorded", recordedActivity: { ...post.activity, posts: sharedPosts } }],
      }));
      const result = async () => (await (await app.request("/social/activity-events/event/results")).json()).participants[0].result;
      assert.equal((await result()).photos[0].latitude, photo.lat);
      process.env.SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED = "true";
      assert.equal((await result()).photos[0].latitude, null);
      delete process.env.SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED;
      sharedPosts = [];
      assert.deepEqual((await result()).photos, []);
      sharedPosts = [post];
      participantID = "stranger";
      assert.equal(await result(), null);
    });
    await context.test("indoor and unconnected authorization remain enforced", async () => {
      post.visibility = "connections";
      post.activity.clientData = { indoor: true };
      const result = await feed();
      assert.equal(result.activity.route, null);
      assert.equal(result.activity.photos[0].latitude, null);
      connected = false;
      assert.equal((await app.request("/social/posts?userId=owner")).status, 404);
      assert.equal((await app.request("/social/posts/post/photos")).status, 404);
    });
  } finally {
    restore.reverse().forEach((fn) => fn());
    if (originalURL === undefined) delete process.env.DATABASE_URL; else process.env.DATABASE_URL = originalURL;
    if (originalSetting === undefined) delete process.env.SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED;
    else process.env.SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED = originalSetting;
    await prisma.$disconnect();
  }
});
