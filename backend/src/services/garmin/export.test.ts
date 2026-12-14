import test from "node:test";
import assert from "node:assert/strict";
import type { PrismaClient } from "@prisma/client";
import { GarminExports, GarminExportError, garminWorkout, garminExportInput } from "./export.js";
import { GarminCipher, GarminProviderFailure, type GarminProduction } from "./production.js";
import type { StandaloneWorkoutCatalogItem } from "../../data/standaloneWorkouts.js";

function effective(): StandaloneWorkoutCatalogItem {
  return { title: "Fixture", sport: "run", steps: [{ id: "one", label: "Easy", durationSeconds: 300, coachingTarget: { phase: "easy", recognizesTargetLock: false } }], guideInstructions: { segments: [{ id: "one", trigger: { type: "elapsed_time", startSeconds: 0, endSeconds: 300 }, effort: { rpeMin: 2, rpeMax: 4, feel: "Easy" }, instruction: "Run easy" }] } } as StandaloneWorkoutCatalogItem;
}
test("workout preserves explicit distance/time, pace direction and RPE instructions without invented targets", () => {
  const value = effective();
  let step = garminWorkout(value).segments[0]!.steps[0]!;
  assert.equal(step.durationType, "TIME"); assert.equal(step.durationValue, 300); assert.equal(step.targetType, "OPEN");
  assert.match(step.description, /Effort 2–4\/10/);
  value.targetDistanceMeters = 1000;
  assert.throws(() => garminWorkout(value), GarminExportError);
  value.guideInstructions.segments[0]!.trigger = { type: "distance", startMeters: 0, endMeters: 1000 };
  value.steps[0]!.coachingTarget!.pace = { reference: "absolute", targetSecondsPerKilometer: 360, athleteReferenceOffsetSeconds: 0, fasterToleranceSeconds: 10, slowerToleranceSeconds: 20 };
  step = garminWorkout(value).segments[0]!.steps[0]!;
  assert.equal(step.durationType, "DISTANCE"); assert.equal(step.durationValue, 1000);
  assert.equal(step.targetValueLow, 1000 / 380); assert.equal(step.targetValueHigh, 1000 / 350);
  value.steps[0]!.coachingTarget!.pace.reference = "athlete_reference";
  assert.throws(() => garminWorkout(value), GarminExportError);
  value.steps[0]!.coachingTarget!.pace = undefined;
  value.guideInstructions.segments[0]!.trigger = { type: "elapsed_time", startSeconds: 0, endSeconds: 0 };
  assert.throws(() => garminWorkout(value), GarminExportError);
});

function fixture(activityType = "run") {
  const rows: any[] = []; let nextID = 0; let routeReads = 0;
  const access: string[] = [];
  const workout = { id: "workout", userId: "one", planVersionId: "plan", status: "planned", modality: "run", stimulus: "easy", title: "Fixture", scheduledDate: new Date("2026-12-12T00:00:00Z"), durationSeconds: 300, distanceMeters: null, targetCalories: null, intensityModel: "rpe", intensityTarget: null, prescription: {}, edits: [], blocks: [{ sortOrder: 0, blockType: "easy", durationSeconds: 300, repeats: 1, restSeconds: null, steps: [{ label: "Easy", kind: "easy", durationSeconds: 300, target: null }] }] };
  let snapshot: any;
  const db: any = {
    $executeRaw: async () => {}, $transaction: async (work: any) => work(db),
    route: { findFirst: async ({ where }: any) => { routeReads++; return where.id === "private" && where.OR[0].ownerId !== "one" ? null : ({ id: "route", activityType, name: "Fixture", distanceM: 1000, elevationGainM: null, geometry: { type: "LineString", coordinates: [[-122, 47], [-122.01, 47.01]] } }); } },
    plannedWorkout: { findFirst: async ({ where }: any) => where.userId === "one" ? workout : null },
    workoutPrescriptionRevision: { upsert: async ({ create }: any) => { snapshot = { ...create, id: "revision" }; return snapshot; }, findUnique: async () => snapshot },
    garminExport: {
      findUnique: async ({ where }: any) => rows.find(row => Object.entries(where.userId_sourceKey_providerHash).every(([key, value]) => row[key] === value)) ?? null,
      create: async ({ data }: any) => { const row = { id: String(++nextID), ...data }; rows.push(row); return { ...row }; },
      update: async ({ where, data }: any) => { const row = rows.find(row => row.id === where.id); Object.assign(row, data); return { ...row }; },
      updateMany: async ({ where, data }: any) => { const row = rows.find(row => row.id === where.id && row.state === where.state); if (!row) return { count: 0 }; Object.assign(row, data); return { count: 1 }; },
    },
  };
  const payloads: any[] = [];
  const calls: string[] = []; let failCreate = false, failSchedule = false, scheduled = false; let rejectCreate = false, rejectSchedule = false;
  let createBarrier: { reached: () => void; wait: Promise<void> } | undefined;
  const provider = {
    exportAccess: async (user: string, permission: string) => { access.push(permission); return { providerHash: `provider-${user}`, generation: "generation" }; },
    exportRequest: async (_user: string, _scope: unknown, path: string, init: RequestInit) => {
      calls.push(`${init.method} ${path}`);
      if (init.body) payloads.push(JSON.parse(String(init.body)));
      if (path.startsWith("/training-api/schedule?")) return scheduled ? [{ workoutId: 123, scheduleId: 456, date: "2026-12-12" }] : [];
      if (path === "/training-api/schedule/") { if (rejectSchedule) { rejectSchedule = false; throw new GarminProviderFailure(412); } scheduled = true; if (failSchedule) throw new Error("response_lost"); return { scheduleId: 456 }; }
      if (rejectCreate) { rejectCreate = false; throw new GarminProviderFailure(429); }
      if (failCreate) throw new Error("response_lost");
      if (createBarrier) { createBarrier.reached(); await createBarrier.wait; }
      return path.includes("courses") ? { courseId: 123 } : { workoutId: 123 };
    },
  };
  return { service: new GarminExports(db as PrismaClient, provider as unknown as GarminProduction, new GarminCipher(Buffer.alloc(32, 4))), calls, payloads, rows, workout, access, routeReads: () => routeReads,
    pauseCreate: () => {
      let reached!: () => void, release!: () => void;
      const started = new Promise<void>(resolve => { reached = resolve; });
      createBarrier = { reached, wait: new Promise<void>(resolve => { release = resolve; }) };
      return { started, release };
    },
    rejectCreate: () => { rejectCreate = true; }, rejectSchedule: () => { rejectSchedule = true; },
    loseCreate: () => { failCreate = true; }, loseSchedule: () => { failSchedule = true; }, hideSchedule: () => { scheduled = false; } };
}
test("unchanged retries create one course; reverse direction has distinct identity; account access is isolated", async () => {
  const f = fixture(); const input = { kind: "course" as const, sourceId: "private" };
  assert.deepEqual(await f.service.send("one", input), { result: "sent" });
  assert.deepEqual(await f.service.send("one", input), { result: "already_sent" });
  assert.equal(f.calls.length, 1);
  await assert.rejects(f.service.send("two", input), GarminExportError); assert.equal(f.calls.length, 1);
  await f.service.send("one", { ...input, reverse: true }); assert.equal(f.calls.length, 2);
});
test("published and generated route sports map explicitly without changing geometry or retry identity", async () => {
  for (const [sport, expected] of [["run", "RUNNING"], ["running", "RUNNING"], ["walk", "HIKING"], ["walking", "HIKING"], ["hiking", "HIKING"], ["bike", "ROAD_CYCLING"], ["cycling", "ROAD_CYCLING"]]) {
    const f = fixture(sport); const input = { kind: "course" as const, sourceId: "route" };
    assert.deepEqual(await f.service.send("one", input), { result: "sent" });
    assert.equal(f.payloads[0].activityType, expected);
    assert.deepEqual(f.payloads[0].geoPoints, [{ latitude: 47, longitude: -122 }, { latitude: 47.01, longitude: -122.01 }]);
    assert.deepEqual(await f.service.send("one", input), { result: "already_sent" });
    assert.equal(f.calls.length, 1);
    await f.service.send("one", { ...input, reverse: true });
    assert.deepEqual(f.payloads[1].geoPoints, [...f.payloads[0].geoPoints].reverse());
  }
});
test("unsupported route sports fail before creating a receipt or calling Garmin", async () => {
  for (const sport of ["swimming", "strength", "mobility", "unknown", ""]) {
    const f = fixture(sport);
    await assert.rejects(f.service.send("one", { kind: "course", sourceId: "route" }), (error: any) => error instanceof GarminExportError && error.code === "unsupported");
    assert.equal(f.calls.length, 0); assert.equal(f.rows.length, 0);
  }
});
test("lost create response durably blocks a duplicate create across retries", async () => {
  const f = fixture(); f.loseCreate(); const input = { kind: "course" as const, sourceId: "route" };
  await assert.rejects(f.service.send("one", input));
  await assert.rejects(f.service.send("one", input), (error: any) => error.code === "unknown");
  assert.equal(f.calls.length, 1);
});
test("lost schedule response reconciles exact workout/date without recreating workout or schedule", async () => {
  const f = fixture(); f.loseSchedule(); const input = { kind: "workout" as const, sourceId: "workout" };
  await assert.rejects(f.service.send("one", input));
  assert.deepEqual(await f.service.send("one", input), { result: "sent" });
  assert.equal(f.calls.filter(c => c === "POST /workoutportal/workout/v2").length, 1);
  assert.equal(f.calls.filter(c => c === "POST /training-api/schedule/").length, 1);
  assert.deepEqual(await f.service.send("one", input), { result: "already_sent" });
});
test("empty reconciliation after unknown schedule never repeats a potentially accepted schedule", async () => {
  const f = fixture(); f.loseSchedule(); const input = { kind: "workout" as const, sourceId: "workout" };
  await assert.rejects(f.service.send("one", input)); f.hideSchedule();
  await assert.rejects(f.service.send("one", input), (error: any) => error.code === "unknown");
  assert.equal(f.calls.filter(c => c === "POST /training-api/schedule/").length, 1);
});
test("edited prescription cannot silently create a new duplicate on retry", async () => {
  const f = fixture(); const input = { kind: "workout" as const, sourceId: "workout" };
  await f.service.send("one", input); f.workout.title = "Changed";
  await assert.rejects(f.service.send("one", input), (error: any) => error.code === "changed");
  assert.equal(f.calls.filter(c => c === "POST /workoutportal/workout/v2").length, 1);
});

test("definite provider rejection allows safe retry, preserving created workout when only scheduling failed", async () => {
  const f = fixture(); f.rejectCreate();
  const course = { kind: "course" as const, sourceId: "route" };
  await assert.rejects(f.service.send("one", course));
  assert.deepEqual(await f.service.send("one", course), { result: "sent" });
  const g = fixture(); g.rejectSchedule();
  const workout = { kind: "workout" as const, sourceId: "workout" };
  await assert.rejects(g.service.send("one", workout));
  assert.deepEqual(await g.service.send("one", workout), { result: "sent" });
  assert.equal(g.calls.filter(c => c === "POST /workoutportal/workout/v2").length, 1);
  assert.equal(g.calls.filter(c => c === "POST /training-api/schedule/").length, 2);
});

test("write guard rejects inactive or replaced Garmin connection before provider I/O", async () => {
  const { GarminProduction } = await import("./production.js");
  let requests = 0;
  const cipher = new GarminCipher(Buffer.alloc(32, 4));
  const row = { active: false, providerHash: "provider", generation: "generation", encryptedLink: cipher.seal({ accessToken: "fixture" }, "connection:one") };
  const db: any = { $executeRaw: async () => {}, garminConnection: { findUnique: async () => row } };
  db.$transaction = async (work: any) => work(db);
  const provider = new GarminProduction(db, { key: Buffer.alloc(32, 4), clientId: "fixture", clientSecret: "fixture", importEnabled: false }, async () => { requests++; return new Response("{}", { status: 200 }); });
  const scope = { providerHash: "provider", generation: "generation" };
  await assert.rejects(provider.exportRequest("one", scope, "/workoutportal/workout/v2", { method: "POST" }));
  row.active = true; row.generation = "reconnected";
  await assert.rejects(provider.exportRequest("one", scope, "/workoutportal/workout/v2", { method: "POST" }));
  assert.equal(requests, 0);
});

test("failed permission lookup preserves committed rotated credentials", async () => {
  const { GarminProduction } = await import("./production.js");
  const previous = process.env.GARMIN_EXPORT_ENABLED;
  process.env.GARMIN_EXPORT_ENABLED = "true";
  const key = Buffer.alloc(32, 4), cipher = new GarminCipher(key);
  const row = { active: true, providerHash: "provider", generation: "generation", encryptedLink: cipher.seal({ accessToken: "old-fixture", refreshToken: "old-refresh", expiresAt: 0, providerUserId: "synthetic", permissions: ["COURSE_IMPORT"] }, "connection:one") };
  const db: any = { $executeRaw: async () => {}, garminConnection: { findUnique: async () => row, update: async ({ data }: any) => Object.assign(row, data) } };
  db.$transaction = async (work: any) => { const before = { ...row }; try { return await work(db); } catch (error) { Object.assign(row, before); throw error; } };
  const provider = new GarminProduction(db, { key, clientId: "fixture", clientSecret: "fixture", importEnabled: false }, async url => String(url).includes("oauth/token")
    ? new Response(JSON.stringify({ access_token: "new-fixture", refresh_token: "new-refresh", token_type: "Bearer", expires_in: 3600 }), { status: 200 })
    : new Response("{}", { status: 412 }));
  try {
    await assert.rejects(provider.exportAccess("one", "COURSE_IMPORT"));
    assert.equal(cipher.open<any>(row.encryptedLink, "connection:one").refreshToken, "new-refresh");
  } finally {
    if (previous === undefined) delete process.env.GARMIN_EXPORT_ENABLED; else process.env.GARMIN_EXPORT_ENABLED = previous;
  }
});

const inlineInput = () => garminExportInput.parse({ kind: "course", course: {
  name: "  Private local course  ", activityType: "running",
  coordinates: [[0, 0, 10], [0, 0.01, 30], [0, 0.02, 25]],
} });

test("inline courses validate strictly before credentials or receipts", async () => {
  const valid = inlineInput() as any;
  assert.equal(valid.course.name, "Private local course");
  for (const patch of [
    { name: "   " }, { name: "a".repeat(129) }, { activityType: "run" },
    { coordinates: [[0, 0]] }, { coordinates: Array(10001).fill([0, 0]) },
    { coordinates: [[181, 0], [0, 0]] }, { coordinates: [[0, -91], [0, 0]] },
    { coordinates: [[NaN, 0], [0, 0]] }, { coordinates: [[0, 0, Infinity], [0, 0]] },
    { coordinates: [[0, 0, 0, 0], [0, 0]] }, { attribution: "unsupported provider field" },
  ]) {
    const f = fixture();
    await assert.rejects(f.service.send("one", { ...valid, course: { ...valid.course, ...patch } }));
    assert.equal(f.access.length, 0); assert.equal(f.rows.length, 0); assert.equal(f.calls.length, 0);
  }
  for (const input of [{ ...valid, sourceId: "route" }, { ...valid, kind: "workout" }, { ...valid, unexpected: true }]) {
    assert.equal(garminExportInput.safeParse(input).success, false);
  }
});

test("inline provider payload derives distance and directional elevation without route reads or persistence", async () => {
  const f = fixture(), input = inlineInput();
  assert.deepEqual(await f.service.send("one", input), { result: "sent" });
  const forward = f.payloads[0];
  assert.equal(forward.courseName, "Private local course");
  assert.ok(Math.abs(forward.distance - 2223.8985) < 0.01);
  assert.equal(forward.elevationGain, 20); assert.equal(forward.elevationLoss, 5);
  assert.equal(f.routeReads(), 0); assert.deepEqual(f.access, ["COURSE_IMPORT"]);
  assert.match(f.rows[0].sourceKey, /^course:inline:[a-f0-9]{64}$/);
  assert.ok(!JSON.stringify(f.rows).includes("Private local course"));
  assert.deepEqual(await f.service.send("one", { ...input, reverse: false }), { result: "already_sent" });
  await f.service.send("one", { ...input, reverse: true });
  const reverse = f.payloads[1];
  assert.deepEqual(reverse.geoPoints, [...forward.geoPoints].reverse());
  assert.equal(reverse.distance, forward.distance);
  assert.equal(reverse.elevationGain, 5); assert.equal(reverse.elevationLoss, 20);
  assert.notEqual(f.rows[0].sourceKey, f.rows[1].sourceKey);
  await f.service.send("two", input);
  assert.equal(f.rows.length, 3); assert.equal(f.calls.length, 3);
});

test("inline retries preserve ambiguous-write protection and allow definite rejection retry", async () => {
  const f = fixture(), input = inlineInput(); f.loseCreate();
  await assert.rejects(f.service.send("one", input));
  await assert.rejects(f.service.send("one", input), (error: any) => error.code === "unknown");
  assert.equal(f.calls.length, 1);
  const g = fixture(); g.rejectCreate();
  await assert.rejects(g.service.send("one", input));
  assert.deepEqual(await g.service.send("one", input), { result: "sent" });
  assert.equal(g.calls.length, 2); assert.equal(g.rows.length, 1);
});

test("inline courses preserve optional altitude and explicit supported sports", async () => {
  for (const [activityType, expected] of [["running", "RUNNING"], ["walking", "HIKING"], ["hiking", "HIKING"], ["cycling", "ROAD_CYCLING"]]) {
    const f = fixture();
    await f.service.send("one", garminExportInput.parse({ kind: "course", course: {
      name: "Fixture", activityType, coordinates: [[179.99, 0, 30], [-179.99, 0], [-179.98, 0, 40]],
    } }));
    assert.equal(f.payloads[0].activityType, expected);
    assert.ok(f.payloads[0].distance < 4000);
    assert.equal(f.payloads[0].elevationGain, 0); assert.equal(f.payloads[0].elevationLoss, 0);
    assert.deepEqual(f.payloads[0].geoPoints[1], { longitude: -179.99, latitude: 0 });
  }
});

test("zero-distance and overflowing elevation courses fail before a receipt or provider write", async () => {
  for (const coordinates of [[[0, 0], [0, 0]], [[0, 0, -1e308], [0, 1, 1e308]]]) {
    const f = fixture();
    await assert.rejects(f.service.send("one", garminExportInput.parse({ kind: "course", course: {
      name: "Fixture", activityType: "running", coordinates,
    } })), (error: any) => error instanceof GarminExportError && error.code === "unsupported");
    assert.equal(f.rows.length, 0); assert.equal(f.calls.length, 0);
  }
});

test("concurrent inline retry observes durable creating claim before first provider response", async () => {
  const f = fixture(), input = inlineInput(), barrier = f.pauseCreate();
  const first = f.service.send("one", input);
  await barrier.started;
  try {
    await assert.rejects(f.service.send("one", input), (error: any) => error.code === "unknown");
    assert.equal(f.calls.length, 1); assert.equal(f.rows.length, 1);
  } finally { barrier.release(); }
  assert.deepEqual(await first, { result: "sent" });
  assert.deepEqual(await f.service.send("one", input), { result: "already_sent" });
});
