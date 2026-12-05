// Bounded isolated PostgreSQL contract check. No existing database or AI calls.
import assert from "node:assert/strict";
import EmbeddedPostgres from "embedded-postgres";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { PrismaClient, Prisma } from "@prisma/client";
import { aiEligibleActivityWhere, aiEligibleCompletionWhere } from "../dist/services/aiActivityPrivacy.js";
import { runAssistantActivityTools } from "../dist/services/assistantActivityTools.js";
import { loadAuthoritativeRunnerState } from "../dist/services/companion/domainToolGateway.js";

if (process.env.DATABASE_URL || process.env.K_SERVICE || process.env.NODE_ENV === "production") throw new Error("Refusing existing or production database");
const backendDir = resolve(fileURLToPath(new URL("..", import.meta.url)));
const dir = mkdtempSync(join(tmpdir(), "plainstride-ai-privacy-"));
const password = randomBytes(24).toString("hex");
const port = 54341;
const url = `postgresql://fixture:${password}@127.0.0.1:${port}/privacy?schema=public`;
const postgres = new EmbeddedPostgres({ databaseDir: join(dir, "postgres"), user: "fixture", password, port, persistent: false, onLog: () => {}, onError: () => {} });
let prisma;
let servicePrisma;
try {
  await postgres.initialise(); await postgres.start();
  const client = postgres.getPgClient("postgres", "127.0.0.1");
  await client.connect(); await client.query('CREATE DATABASE privacy'); await client.end();
  const push = spawnSync(join(backendDir, "node_modules/.bin/prisma"), ["db", "push", "--skip-generate"], { cwd: backendDir, env: { ...process.env, DATABASE_URL: url }, encoding: "utf8" });
  assert.equal(push.status, 0, "fixture schema setup");
  prisma = new PrismaClient({ datasources: { db: { url } } });
  await prisma.user.create({ data: { id: "privacy-user", username: "privacy-user", displayName: "Fixture" } });
  const rows = [
    { id: "native-null", clientData: Prisma.DbNull },
    { id: "native-json-null", clientData: Prisma.JsonNull },
    { id: "native-empty", clientData: {} },
    { id: "native-source-empty", clientData: { source: {} } },
    { id: "native-source-null", clientData: { source: { kind: null } } },
    { id: "health-garmin", clientData: { source: { kind: "healthKit", bundleIdentifier: "com.garmin.connect.mobile" } } },
    { id: "key-garmin", importSourceKey: "garmin:hash", clientData: {} },
    { id: "json-garmin", clientData: { source: { kind: "garmin" } } },
    { id: "both-garmin", importSourceKey: "garmin:hash2", clientData: { source: { kind: "garmin" } } },
  ];
  for (const row of rows) await prisma.activity.create({ data: { userId: "privacy-user", type: "running", startedAt: new Date(), durationSecs: 100, distanceM: 1000, ...row } });
  const eligible = await prisma.activity.findMany({ where: { userId: "privacy-user", AND: aiEligibleActivityWhere() }, select: { id: true } });
  assert.deepEqual(eligible.map(row => row.id).sort(), rows.slice(0, 6).map(row => row.id).sort());
  const aggregate = await prisma.activity.aggregate({ where: { userId: "privacy-user", AND: aiEligibleActivityWhere() }, _sum: { distanceM: true }, _count: true });
  assert.equal(aggregate._count, 6); assert.equal(aggregate._sum.distanceM, 6000);
  const assistant = await runAssistantActivityTools({ prisma, userId: "privacy-user", prompt: "recent history" });
  assert.equal(assistant.context.recentActivities.length, 6);
  const companion = await loadAuthoritativeRunnerState(prisma, "privacy-user", "UTC");
  assert.equal(companion.recentActivities.length, 6); assert.equal(companion.weeklyAggregate._count, 6);
  // Ordinary history remains unchanged, while nested and standalone completion
  // reads both exclude linked Garmin facts and preserve manual completion.
  assert.equal(await prisma.activity.count({ where: { userId: "privacy-user" } }), 9);
  const goal = await prisma.trainingGoal.create({ data: { userId: "privacy-user", type: "fitness", priority: "normal" } });
  const plan = await prisma.trainingPlan.create({ data: { userId: "privacy-user", goalId: goal.id } });
  const version = await prisma.trainingPlanVersion.create({ data: { planId: plan.id, versionNumber: 1, reason: "fixture", summary: "fixture" } });
  const workout = await prisma.plannedWorkout.create({ data: { userId: "privacy-user", planVersionId: version.id, scheduledDate: new Date(new Date().toISOString().slice(0, 10)), modality: "run", stimulus: "easy", title: "fixture", durationSeconds: 100, intensityModel: "easy" } });
  for (const [id, activityId] of [["manual", null], ["native-completion", "native-null"], ["garmin-completion", "key-garmin"], ["json-garmin-completion", "json-garmin"]]) {
    await prisma.workoutCompletion.create({ data: { id, userId: "privacy-user", plannedWorkoutId: workout.id, activityId } });
  }
  const completions = await prisma.workoutCompletion.findMany({ where: { userId: "privacy-user", AND: aiEligibleCompletionWhere() } });
  assert.deepEqual(completions.map(row => row.id).sort(), ["manual", "native-completion"]);
  const nested = await prisma.plannedWorkout.findUnique({ where: { id: workout.id }, include: { completions: { where: aiEligibleCompletionWhere() } } });
  assert.equal(nested.completions.length, 2);
  const { recordWorkoutCompletion, manuallyCompleteWorkout, reconcileUploadedWorkout } = await import("../dist/services/planning/workoutCompletion.js");
  for (const id of ["key-garmin", "json-garmin"]) {
    await assert.rejects(recordWorkoutCompletion(prisma, "privacy-user", workout.id, { activityId: id }));
    await assert.rejects(manuallyCompleteWorkout(prisma, "privacy-user", workout.id, { manualAction: "link", activityId: id }));
    const row = await prisma.activity.findUnique({ where: { id } });
    assert.equal(await reconcileUploadedWorkout(prisma, "privacy-user", row, null), undefined);
  }
  assert.equal((await prisma.plannedWorkout.findUnique({ where: { id: workout.id } })).status, "planned");
  process.env.DATABASE_URL = url;
  const { getPrismaClient } = await import("../dist/services/prisma.js");
  servicePrisma = getPrismaClient();
  const { submitWorkoutFeedback } = await import("../dist/services/personalization/personalizationService.js");
  for (const id of ["key-garmin", "json-garmin"]) {
    await assert.rejects(submitWorkoutFeedback("privacy-user", { activityId: id, workoutId: workout.id, idempotencyKey: "00000000-0000-4000-8000-000000000001", recordedAt: new Date().toISOString(), effort: "tooHard" }), { name: "GarminActivityAIExclusionError" });
  }
  assert.equal(await prisma.workoutFeedback.count(), 0);
  assert.equal(await prisma.runnerInsight.count(), 0);
  assert.equal(await prisma.runnerModelVersion.count(), 0);
  assert.equal(await manuallyCompleteWorkout(prisma, "privacy-user", workout.id, { manualAction: "link", activityId: "native-null" }), true);
  assert.equal((await prisma.plannedWorkout.findUnique({ where: { id: workout.id } })).status, "completed");
  assert.equal((await prisma.workoutCompletion.findFirst({ where: { plannedWorkoutId: workout.id } })).activityId, "native-null");
  console.info("AI activity privacy: PostgreSQL null/JSON/key predicate, filtered assistant + companion aggregates, unchanged history + completion/feedback projection guards passed");
} finally {
  await servicePrisma?.$disconnect();
  await prisma?.$disconnect(); await postgres.stop(); rmSync(dir, { recursive: true, force: true });
}
