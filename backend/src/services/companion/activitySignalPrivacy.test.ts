import test from "node:test";
import assert from "node:assert/strict";
import type { PrismaClient } from "@prisma/client";
import { companionTurnRequestSchema, situationalSignalInputSchema } from "./contracts.js";
import { legacyAssistantConversationKey, sanitizeAutomaticTodayRequest } from "./activitySignalPrivacy.js";
import { getRelevantSituationalSignals, ingestSituationalSignals } from "./situationalIntelligence.js";
import { compileCompanionContext } from "./contextCompiler.js";
import { compileLiveCoachContext } from "../liveCoach/liveCoachContextCompiler.js";

const native = { id: "native-canonical", clientActivityId: "native-uuid", importSourceKey: null, clientData: { source: { kind: "appleHealth" } } };
const garmin = { id: "garmin-canonical", clientActivityId: "garmin-uuid", importSourceKey: "garmin:fixture", clientData: null, deletedAt: new Date() };
const jsonGarmin = { id: "json-canonical", clientActivityId: "json-uuid", importSourceKey: null, clientData: { source: { kind: "garmin" } } };
function signal(id: string, value = id) {
  return situationalSignalInputSchema.parse({ idempotencyKey: id, type: "activity_completed", value, source: "ios_local_activity_store", scope: { activity_id: id }, observedAt: "2026-12-05T00:00:00Z", freshUntil: "2099-12-06T00:00:00Z" });
}
const storedSignals = [signal("GARMIN-UUID", "private-garmin-summary"), signal("json-canonical", "private-json-summary"), signal("native-canonical", "native-summary")].map((s, i) => ({ ...s, id: i, freshUntil: new Date(s.freshUntil) }));
function fixture() {
  const queries: unknown[] = [];
  const writes: unknown[] = [];
  const empty = { findMany: async () => [], findFirst: async () => null, findUnique: async () => null };
  const prisma = {
    user: empty, runnerProfile: empty, guideProfile: empty, trainingPlan: empty, plannedWorkout: empty,
    readinessCheckIn: empty, runnerModelVersion: empty, runnerBelief: empty, companionEpisode: empty,
    workoutFeedback: empty, runnerInsight: empty,
    activity: {
      findMany: async (args: any) => {
        if (args.select?.importSourceKey) {
          queries.push(args);
          assert.equal(args.where.userId, "owner");
          assert.equal(args.where.deletedAt, undefined);
          assert.equal(args.where.OR[1].clientActivityId.mode, "insensitive");
          const ids: string[] = args.where.OR[0].id.in.map((id: string) => id.toLowerCase());
          return [native, garmin, jsonGarmin].filter(a => ids.includes(a.id.toLowerCase()) || ids.includes(a.clientActivityId.toLowerCase()));
        }
        return [];
      },
      aggregate: async () => ({ _count: 0, _sum: {} }),
    },
    situationalSignal: { findMany: async () => storedSignals, upsert: async (args: unknown) => { writes.push(args); return args; } },
    companionConversationState: { findUnique: async () => ({ compactSummary: "private-old-today-summary", lastMessages: [{ text: "private-old-today-message" }] }) },
    contextManifest: { create: async () => ({ id: "manifest" }) },
  } as unknown as PrismaClient;
  return { prisma, queries, writes };
}
function automatic(signals = [signal("GARMIN-UUID")]) {
  return companionTurnRequestSchema.parse({ task: "adapt_today", surface: "today", conversationKey: "ios-today", prompt: "What is the one most useful thing for me to know about today's training? private-garmin-summary", signals, currentEntityIds: ["GARMIN-UUID"], recentMessages: [{ role: "assistant", text: "private-recent" }] });
}

test("ingestion and stored replay exclude Garmin via same-user canonical/client IDs including tombstones", async () => {
  const { prisma, writes, queries } = fixture();
  await ingestSituationalSignals(prisma, "owner", [signal("GARMIN-UUID"), signal("garmin-canonical"), signal("json-canonical"), signal("NATIVE-UUID"), signal("unsynced-native")]);
  assert.equal(writes.length, 2); // Unresolved general intake remains unchanged.
  assert.equal(queries.length, 1); // Batched per boundary.
  const signals = await getRelevantSituationalSignals(prisma, "owner");
  assert.deepEqual(signals.map(s => s.value), ["native-summary"]);
});

test("automatic Today replaces Garmin/unresolved prose and IDs while preserving native and user-authored requests", async () => {
  const { prisma } = fixture();
  for (const id of ["GARMIN-UUID", "garmin-canonical", "json-canonical", "unknown-other-user-id"]) {
    const safe = await sanitizeAutomaticTodayRequest(prisma, "owner", automatic([signal(id)]));
    assert.equal(safe.prompt.includes("private"), false);
    assert.deepEqual(safe.signals, []);
    assert.deepEqual(safe.currentEntityIds, []);
    assert.deepEqual(safe.recentMessages, []);
  }
  const nativeRequest = automatic([signal("NATIVE-UUID")]);
  assert.equal(await sanitizeAutomaticTodayRequest(prisma, "owner", nativeRequest), nativeRequest);
  const authored = { ...automatic(), surface: "assistant" as const, conversationKey: "my-question", prompt: "My explicitly authored question" };
  assert.equal(await sanitizeAutomaticTodayRequest(prisma, "owner", authored), authored);
});

test("actual Companion and live coach contexts omit stored Garmin signals and old automatic Today checkpoint", async () => {
  const { prisma } = fixture();
  const request = await sanitizeAutomaticTodayRequest(prisma, "owner", automatic());
  const companion = await compileCompanionContext(prisma, "owner", request);
  const encoded = JSON.stringify(companion);
  assert.equal(encoded.includes("private"), false);
  assert.ok(encoded.includes("native-summary"));
  const live = await compileLiveCoachContext(prisma, "owner", {
    locale: "en", measurementUnitSystem: "metric", sessionIntent: { activityType: "running", goalType: "freestyle" },
  } as Parameters<typeof compileLiveCoachContext>[2]);
  assert.equal(live.serialized.includes("private"), false);
  assert.ok(live.serialized.includes("native-summary"));
  const authored = await compileCompanionContext(prisma, "owner", { ...request, conversationKey: "user-conversation", prompt: "User question" });
  assert.ok(JSON.stringify(authored).includes("private-old-today-summary")); // Other checkpoints remain supported.
});


test("unsafe automatic completions retain weather/native evidence and lookup failures fail closed", async () => {
  const { prisma } = fixture();
  const weather = { ...signal("weather"), type: "weather.current", scope: {}, value: "safe-weather" };
  const request = automatic([signal("GARMIN-UUID"), signal("NATIVE-UUID"), weather]);
  const safe = await sanitizeAutomaticTodayRequest(prisma, "owner", request);
  assert.deepEqual(safe.signals.map(s => s.value), ["NATIVE-UUID", "safe-weather"]);
  const noIdentity = automatic([{ ...signal("missing"), scope: {} }]);
  assert.deepEqual((await sanitizeAutomaticTodayRequest(prisma, "owner", noIdentity)).signals, []);
  Object.assign(prisma.activity, { findMany: async () => { throw new Error("lookup unavailable"); } });
  await assert.rejects(sanitizeAutomaticTodayRequest(prisma, "owner", request), /lookup unavailable/);
  await assert.rejects(getRelevantSituationalSignals(prisma, "owner"), /lookup unavailable/);
});

test("legacy adapter isolates current import-ready clients without changing older clients", () => {
  assert.equal(legacyAssistantConversationKey("ios-summary-import-v1"), "legacy-assistant-ios-summary-import-v1");
  assert.equal(legacyAssistantConversationKey("android-summary-import-v1"), "legacy-assistant-android-summary-import-v1");
  for (const capability of [undefined, "", "android-summary-import-v0", "ios-summary-import-v0"]) {
    assert.equal(legacyAssistantConversationKey(capability), "legacy-assistant");
  }
});
