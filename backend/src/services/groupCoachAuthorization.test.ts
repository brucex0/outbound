import assert from "node:assert/strict";
import test from "node:test";
import type { Prisma } from "@prisma/client";
import { coachSnapshot, GroupCoachDenied, coachWatchExpiry } from "./groupCoachAuthorization.js";
import { access, VoiceDenied } from "./liveVoiceAuthorization.js";

function fixture() {
  const now = new Date();
  const event = { id: "event", creatorId: "coach", groupId: "group", kind: "scheduled", startsAt: now, endsAt: new Date(+now + 3600_000), createdAt: new Date(+now - 3600_000), closedAt: null as Date | null, status: "active", title: "Run", activityType: "run" };
  const roster = ["coach", "runner", "gps-off"].map(userId => ({ id: `event-${userId}`, userId, startedAt: new Date(+now - 60_000), voiceEndedAt: null as Date | null, outcome: null as string | null, resolvedAt: null as Date | null, status: "participating" }));
  const members = roster.map(p => ({ userId: p.userId, joinedAt: event.createdAt }));
  const blocks: { blockerId: string; blockedId: string }[] = [];
  const sharing = { id: "sharing-runner", userId: "runner", displayName: "Runner", status: "active", locationConsentConfirmed: true, joinedAt: now, lastLocationAt: now, lastLocation: { latitude: 47, longitude: -122, accuracyM: 8 }, lastActivitySnapshot: { distanceM: 10 } };
  const session = { id: "session", participants: [sharing], status: "active", endedAt: null, expiresAt: new Date(+now + 3600_000) };
  let paywall = false, entitled = true, archived = false;
  const db = {
    activityEvent: { findUnique: async () => event },
    activityEventParticipant: { findMany: async () => roster },
    groupMember: { findMany: async () => members },
    socialGroup: { findUnique: async () => ({ lifecycle: archived ? "archived" : "active" }) },
    socialBlock: { findMany: async () => blocks },
    liveGroupSession: { findUnique: async () => session },
    user: { findMany: async () => roster.map(p => ({ id: p.userId, displayName: p.userId, username: p.userId })) },
    featureControl: { findUnique: async () => ({ enabled: paywall }) },
    featureEntitlement: { count: async () => entitled ? 1 : 0 },
  } as unknown as Prisma.TransactionClient;
  return { db, now, event, roster, members, blocks, sharing, session, paywall: (value: boolean) => { paywall = value; }, entitlement: (value: boolean) => { entitled = value; }, archive: () => { archived = true; } };
}

test("remote coach map is read only and independent of recording/voice entitlement", async () => {
  const f = fixture(); f.roster[0].voiceEndedAt = f.now; f.paywall(true); f.entitlement(false);
  const snapshot = await coachSnapshot(f.db, "event", "coach", f.now);
  assert.equal(snapshot.sessionId, "session");
  assert.equal(snapshot.participants.find(p => p.userId === "runner")!.lastLocationAt, f.now);
  assert.equal(snapshot.participants.find(p => p.userId === "gps-off")!.lastLocation, null);
  assert.equal(snapshot.participants.find(p => p.userId === "runner")!.voiceState, "unavailable");
  assert.equal(f.session.participants.length, 1, "opening does not create coach map membership");
  assert.equal(f.sharing.status, "active");
});

test("revoked consent and finished participation suppress fixes without disabling GPS-off voice", async () => {
  const f = fixture(); f.sharing.status = "left";
  const snapshot = await coachSnapshot(f.db, "event", "coach", f.now);
  assert.equal(snapshot.participants.find(p => p.userId === "runner")!.lastLocation, null);
  assert.equal(snapshot.participants.find(p => p.userId === "gps-off")!.voiceState, "available");
  f.sharing.status = "active"; f.roster[1].voiceEndedAt = f.now;
  assert.notEqual((await coachSnapshot(f.db, "event", "coach", f.now)).participants.find(p => p.userId === "runner")!.lastLocation, null, "voice termination does not revoke separate location consent");
  f.sharing.status = "finished";
  assert.equal((await coachSnapshot(f.db, "event", "coach", f.now)).participants.find(p => p.userId === "runner")!.lastLocation, null);
});

test("organizer-only snapshot enforces closure, scheduled expiry, membership, blocks and archive", async () => {
  const f = fixture();
  await assert.rejects(coachSnapshot(f.db, "event", "runner", f.now), (e: unknown) => e instanceof GroupCoachDenied && e.status === 404);
  f.event.closedAt = f.now;
  await assert.rejects(coachSnapshot(f.db, "event", "coach", f.now), (e: unknown) => e instanceof GroupCoachDenied && e.status === 410);
  f.event.closedAt = null;
  await assert.rejects(coachSnapshot(f.db, "event", "coach", new Date(+f.now + 8 * 3600_000)), (e: unknown) => e instanceof GroupCoachDenied && e.status === 410);
  f.blocks.push({ blockerId: "runner", blockedId: "coach" });
  await assert.rejects(coachSnapshot(f.db, "event", "coach", f.now), GroupCoachDenied);
  f.blocks.length = 0; f.members.splice(0, 1);
  await assert.rejects(coachSnapshot(f.db, "event", "coach", f.now), GroupCoachDenied);
  f.members.push({ userId: "coach", joinedAt: f.now }); f.archive();
  await assert.rejects(coachSnapshot(f.db, "event", "coach", f.now), GroupCoachDenied);
});

test("coach identity survives own workout finish while runner end and rejoin change authorization", async () => {
  const f = fixture();
  const before = await access(f.db, "group", "event", "coach");
  f.roster[0].voiceEndedAt = f.now;
  const after = await access(f.db, "group", "event", "coach");
  assert.equal(before.role, "coach"); assert.equal(after.startedAt?.getTime(), before.startedAt?.getTime());
  assert.equal(after.participants.filter(p => p.userId === "coach").length, 1);
  assert(after.participants.some(p => p.userId === "gps-off"));
  f.roster[1].voiceEndedAt = f.now;
  await assert.rejects(access(f.db, "group", "event", "runner"), VoiceDenied);
  f.roster[1].voiceEndedAt = null; f.roster[1].startedAt = f.now;
  assert.equal((await access(f.db, "group", "event", "runner")).startedAt, f.now);
  f.members[0].joinedAt = f.now;
  assert.notEqual((await access(f.db, "group", "event", "coach")).startedAt?.getTime(), before.startedAt?.getTime());
});

test("voice waits before canonical start and room lifetime cannot drift after host finish", async () => {
  const f = fixture();
  const first = await access(f.db, "group", "event", "coach");
  f.roster[0].voiceEndedAt = f.now; f.roster[0].outcome = "completed";
  f.roster[1].startedAt = f.now;
  assert.equal((await access(f.db, "group", "event", "coach")).expiresAt.getTime(), first.expiresAt.getTime());
  for (const p of f.roster) p.startedAt = null as unknown as Date;
  await assert.rejects(access(f.db, "group", "event", "coach"), (e: unknown) => e instanceof VoiceDenied && e.status === 409 && e.code === "voice_waiting");
  f.event.kind = "adhoc";
  assert.equal(coachWatchExpiry(f.event), f.event.endsAt);
});


test("ad hoc blocked nonhost peers cannot read or send one another while coach stays reachable", async () => {
  const f = fixture(); f.event.kind = "adhoc"; f.event.groupId = null as unknown as string;
  f.blocks.push({ blockerId: "runner", blockedId: "gps-off" });
  const runner = await access(f.db, "group", "event", "runner");
  assert(!runner.participants.some(p => p.userId === "gps-off"));
  assert(runner.participants.some(p => p.userId === "coach"));
  const other = await access(f.db, "group", "event", "gps-off");
  assert(!other.participants.some(p => p.userId === "runner"));
});
