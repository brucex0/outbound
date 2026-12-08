import assert from "node:assert/strict";
import { Prisma } from "@prisma/client";
import { getPrismaClient } from "../dist/services/prisma.js";
import { createActivityEvent, ensureAdhocActivityEvent } from "../dist/services/activityEvents.js";

// Exercise the production creation/reuse boundary without a database or user data.
const prisma = getPrismaClient();
const original = Object.fromEntries(["findUnique", "findUniqueOrThrow", "create"].map(key => [key, prisma.activityEvent[key]]));
let existing = null;
let createdData;
prisma.activityEvent.findUnique = async () => existing;
prisma.activityEvent.create = async ({ data }) => { createdData = data; return { id: "fixture-event", ...data }; };
try {
  for (const requestedTitle of ["Run", "Workout intervals", "一起跑步", "Run together now"]) {
    const result = await ensureAdhocActivityEvent("fixture-user", requestedTitle, "running");
    assert.equal(result.event.title, "Run together");
    assert.equal(result.created, true);
    assert.equal(createdData.activityType, "running");
    assert.equal(createdData.participants.create.userId, "fixture-user");
    assert.equal(createdData.kind, "adhoc");
  }
  existing = { id: "retained-event", title: "Existing room title", closedAt: null, endsAt: new Date(Date.now() + 60_000) };
  assert.deepEqual(await ensureAdhocActivityEvent("fixture-user", "Run", "running"), { event: existing, created: false });
  existing = null;
  prisma.activityEvent.create = async () => { throw new Prisma.PrismaClientKnownRequestError("unique slot", { code: "P2002", clientVersion: "fixture" }); };
  const concurrentWinner = { id: "winner", title: "Run together" };
  prisma.activityEvent.findUniqueOrThrow = async () => concurrentWinner;
  assert.deepEqual(await ensureAdhocActivityEvent("fixture-user", "Workout", "running"), { event: concurrentWinner, created: false });
  prisma.activityEvent.create = async ({ data }) => data;
  assert.equal((await createActivityEvent({ creatorId: "fixture-user", kind: "scheduled", title: "Sunday long run" })).title, "Sunday long run");
  console.log("Adhoc titles: canonical new creation, retained reuse, concurrency winner and scheduled title preservation passed.");
} finally {
  Object.assign(prisma.activityEvent, original);
  await prisma.$disconnect();
}
