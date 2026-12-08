import assert from "node:assert/strict";
import test from "node:test";
import { Hono } from "hono";
import social from "./social.js";
import { getPrismaClient } from "../services/prisma.js";
import type { AppEnv, AuthContext } from "../types/hono.js";

test("organizer open-room lookup is authenticated, private and read-only", async (t) => {
  process.env.DATABASE_URL ??= "postgresql://unused:unused@localhost:1/unused";
  const prisma = getPrismaClient();
  const originals = { user: prisma.user.findUnique, event: prisma.activityEvent.findUnique,
    participant: prisma.activityEventParticipant.findUnique, invite: prisma.invitation.findFirst };
  let event: any = { id: "room", creatorId: "owner", kind: "adhoc", closedAt: null, status: "active", endsAt: new Date(Date.now() + 60_000) };
  let participant: any = { status: "going", outcome: null };
  let invitation: any = { shareToken: "reusable-fixture" };
  let inviteReads = 0;
  prisma.user.findUnique = (async () => ({ id: "owner", displayName: "Owner", calendarTimeZone: "America/Los_Angeles" })) as any;
  prisma.activityEvent.findUnique = (async (args: any) => {
    assert.ok(args.where.id === "room" || args.where.activeAdhocCreatorId === "owner");
    return event;
  }) as any;
  prisma.activityEventParticipant.findUnique = (async () => participant) as any;
  prisma.invitation.findFirst = (async (args: any) => {
    inviteReads++;
    assert.equal(args.where.recipientId, null, "never return a targeted invitation");
    assert.equal(args.where.kind, "activityEvent");
    assert.equal(args.where.status, "pending");
    assert.deepEqual(args.where.shareToken, { not: null });
    assert.ok(args.where.expiresAt.gt > new Date(Date.now() - 1_000));
    assert.equal(args.where.activityEvent.creatorId, "owner");
    assert.equal(args.where.activityEvent.closedAt, null);
    assert.deepEqual(args.where.activityEvent.participants.some, { userId: "owner", status: "going", outcome: null });
    return invitation;
  }) as any;
  const auth: AuthContext = { subject: "owner", authenticationKind: "plainstride", provider: "plainstride", providerSubject: "owner", internalUserId: "owner", sessionId: "fixture",
    email: null, emails: [], emailVerified: false, name: null, picture: null, phoneNumber: null, phoneNumbers: [] };
  const app = new Hono<AppEnv>();
  app.use("*", async (c, next) => { c.set("auth", auth); await next(); });
  app.route("/social", social);
  const read = async (query = "?activityEventId=room") => {
    const response = await app.request(`/social/activity-events/open-room${query}`);
    assert.equal(response.headers.get("cache-control"), "no-store");
    return response;
  };
  try {
    await t.test("exact read and cap-independent discovery return the issued URL", async () => {
      for (const query of ["?activityEventId=room", ""]) {
        const response = await read(query);
        assert.equal(response.status, 200);
        const body = await response.json();
        assert.equal(body.room.activityEventId, "room");
        assert.match(body.room.invitationURL, /reusable-fixture$/);
      }
    });
    await t.test("no valid reusable invitation returns null without creating one", async () => {
      invitation = null;
      assert.deepEqual(await (await read()).json(), { room: { activityEventId: "room", invitationURL: null } });
    });
    await t.test("non-owner and missing exact room disclose nothing", async () => {
      event.creatorId = "other";
      assert.equal((await read()).status, 404);
      event = null;
      assert.equal((await read()).status, 404);
      assert.deepEqual(await (await read("")).json(), { room: null });
    });
    await t.test("closed expired cancelled scheduled resolved and departed rooms cannot expose QR", async () => {
      const before = inviteReads;
      const base = { id: "room", creatorId: "owner", kind: "adhoc", closedAt: null, status: "active", endsAt: new Date(Date.now() + 60_000) };
      for (const change of [{ closedAt: new Date() }, { endsAt: new Date(0) }, { status: "cancelled" }, { kind: "scheduled" }]) {
        event = { ...base, ...change };
        assert.equal((await read()).status, 409);
      }
      event = base;
      for (const change of [{ status: "left", outcome: null }, { status: "going", outcome: "finished" }, null]) {
        participant = change;
        assert.equal((await read()).status, 409);
      }
      assert.equal(inviteReads, before);
    });
    await t.test("requires authenticated user", async () => {
      const unauthenticated = new Hono<AppEnv>();
      unauthenticated.route("/social", social);
      assert.equal((await unauthenticated.request("/social/activity-events/open-room")).status, 401);
    });
  } finally {
    prisma.user.findUnique = originals.user; prisma.activityEvent.findUnique = originals.event;
    prisma.activityEventParticipant.findUnique = originals.participant; prisma.invitation.findFirst = originals.invite;
  }
});
