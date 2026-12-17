import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import EmbeddedPostgres from "embedded-postgres";
import { Hono } from "hono";
import type { AppEnv, AuthContext } from "../../types/hono.js";
import { accountDateLabel } from "../accountCalendar.js";

async function freePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const server = createServer();
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => {
      const { port } = server.address() as { port: number };
      server.close(() => resolve(port));
    });
  });
}

test("plan pause and return preserve canonical receipts and private reason across the pause lifecycle", { timeout: 120_000 }, async () => {
  const dir = await mkdtemp(join(tmpdir(), "plainstride-plan-return-"));
  const port = await freePort();
  const pg = new EmbeddedPostgres({ databaseDir: join(dir, "pg"), user: "postgres", password: "fixture-only", port, persistent: false, onLog: () => {}, onError: () => {} });
  const previousURL = process.env.DATABASE_URL;
  let db: ReturnType<typeof import("../prisma.js")["getPrismaClient"]> | undefined;
  try {
    await pg.initialise();
    await pg.start();
    await pg.createDatabase("return_test");
    process.env.DATABASE_URL = `postgresql://postgres:fixture-only@127.0.0.1:${port}/return_test`;
    execFileSync("node_modules/.bin/prisma", ["db", "push", "--skip-generate"], { env: process.env, stdio: "pipe" });
    db = (await import("../prisma.js")).getPrismaClient();
    const { refreshGeneratedPlan } = await import("./planRefresh.js");
    const router = (await import("../../routes/planning.js")).default;
    const userId = "plan-return-runner";
    const timeZone = "America/Los_Angeles";
    const today = accountDateLabel(new Date(), timeZone);
    const date = (days: number) => new Date(today.getTime() + days * 86_400_000);
    const label = (days: number) => date(days).toISOString().slice(0, 10);
    const app = new Hono<AppEnv>();
    app.use("*", async (c, next) => {
      c.set("auth", c.req.header("X-Fixture-User") ? { internalUserId: c.req.header("X-Fixture-User") } as AuthContext : null);
      await next();
    });
    app.route("/v1/planning", router);
    const request = (path: string, body?: unknown, authenticated = true) => app.request(`/v1/planning/plan-changes/${path}`, {
      headers: { "Content-Type": "application/json", ...(authenticated ? { "X-Fixture-User": userId } : {}) },
      ...(body === undefined ? {} : { method: "POST", body: JSON.stringify(body) }),
    });
    const response = async (path: string, status: number, body?: unknown) => {
      const result = await request(path, body);
      const payload = await result.json();
      assert.equal(result.status, status, JSON.stringify(payload));
      return payload;
    };
    const context = () => response("context", 200);
    assert.equal((await request("context", undefined, false)).status, 401);
    await db.user.create({ data: { id: userId, username: userId, displayName: "Synthetic Runner", calendarTimeZone: timeZone } });
    await db.calibrationProgram.create({ data: { userId, status: "skipped", targetSessionCount: 3, currentSession: "comfortableRun" } });
    const goal = await db.trainingGoal.create({ data: { userId, type: "eventPreparation", targetDate: date(60), targetDistanceMeters: 21_097.5,
      priority: "normal", maxSessionMinutes: 90, preferredDays: ["mon", "wed", "sat"], constraints: { preferredLongRunDays: ["sat"] } } });
    const plan = await db.trainingPlan.create({ data: { userId, goalId: goal.id, createdAt: date(-12) } });
    for (let week = 0; week < 5; week++) {
      await db.activity.createMany({ data: [[2, 40], [4, 40], [6, 80]].map(([days, minutes]) => ({ userId, type: "running",
        startedAt: date(-days - 7 * week), durationSecs: minutes * 60, distanceM: minutes * 165 })) });
    }
    await refreshGeneratedPlan(userId);
    assert.ok(await db.plannedWorkout.count({ where: { userId, stimulus: "longEndurance" } }) > 0);
    const command = (change: object, reason?: string | null) => ({ planId: plan.id, idempotencyKey: randomUUID(), change, reason });
    const draft = async (input: ReturnType<typeof command>) => ({
      ...(await response("preview", 200, input)), idempotencyKey: input.idempotencyKey,
    });
    const apply = ({ previewId, idempotencyKey }: { previewId: string; idempotencyKey: string }) => response("apply", 200, { previewId, idempotencyKey });
    const pause = (fromDate: string, reminderDate: string | null, reason?: string | null) => draft(command({ operation: "pause", fromDate, reminderDate }, reason));
    const undo = async (commandId: string) => apply(await draft(command({ operation: "undo", commandId })));

    const initialPause = await pause(label(0), label(3), "illness");
    assert.equal((await context()).pauseReason, null);
    assert.equal((await request("context")).headers.get("Cache-Control"), "private, no-store");
    await apply(initialPause);
    assert.equal((await context()).pauseReason, "illness");
    const edited = await pause(label(0), label(7), "recovery");
    assert.equal((await context()).pauseReason, "illness");
    await apply(edited);
    assert.equal((await context()).pauseReason, "recovery");
    await undo(edited.previewId);
    assert.equal((await context()).pauseReason, "illness");
    await apply(await pause(label(0), label(5)));
    assert.equal((await context()).pauseReason, "illness");
    const cleared = await pause(label(0), label(5), null);
    await apply(cleared);
    assert.equal((await context()).pauseReason, null);
    await undo(cleared.previewId);
    assert.equal((await context()).pauseReason, "illness");

    // Age synthetic history outside the load window to model a break that removes support for a long dose.
    for (const activity of await db.activity.findMany({ where: { userId } })) {
      await db.activity.update({ where: { id: activity.id }, data: { startedAt: new Date(activity.startedAt.getTime() - 35 * 86_400_000) } });
    }
    const guarded = command({ operation: "resume", scheduledOnly: true });
    assert.equal((await response("preview", 409, guarded)).code, "pause_started");
    assert.equal(await db.planChangeCommand.count({ where: { idempotencyKey: guarded.idempotencyKey } }), 0);
    const resumeInput = command({ operation: "resume" }, "travel");
    const resume = await draft(resumeInput);
    assert.equal((await draft(resumeInput)).previewId, resume.previewId);
    assert.ok(resume.after.length > 0);
    assert.equal(await db.trainingPlanVersion.count({ where: { planId: plan.id } }), 1);
    assert.equal(await db.plannedWorkout.count({ where: { id: { in: resume.after.map((row: { id: string }) => row.id) } } }), 0);
    assert.equal((await context()).pauseReason, "illness");
    const receipt = await db.planChangeCommand.findUniqueOrThrow({ where: { id: resume.previewId } });
    assert.equal(receipt.reason, "illness");
    assert.equal(JSON.stringify(resume).includes('"illness"'), false);
    const applied = await apply(resume);
    assert.equal(JSON.stringify(applied).includes('"illness"'), false);
    const resumed = await context();
    assert.equal(resumed.pauseReason, null);
    assert.equal(resumed.availability.paused, false);
    assert.deepEqual(resumed.workouts, resume.after);
    const version = await db.trainingPlanVersion.findFirstOrThrow({ where: { planId: plan.id }, orderBy: { versionNumber: "desc" },
      include: { workouts: { include: { blocks: { include: { steps: true } } } } } });
    assert.equal((version.engineDecision as { explicitLongRunDoseDeferred?: boolean }).explicitLongRunDoseDeferred, true);
    assert.ok(version.workouts.every(row => row.scheduledDate >= today && row.stimulus !== "longEndurance" && row.durationSeconds <= 1800));
    const savedAfter = receipt.after as unknown as { rows: Array<{ blocks: Array<{ id: string; steps: Array<{ id: string }> }> }> };
    assert.deepEqual(version.workouts.flatMap(row => row.blocks.flatMap(block => block.steps.map(step => step.id))).sort(),
      savedAfter.rows.flatMap(row => row.blocks.flatMap(block => block.steps.map(step => step.id))).sort());
    const savedGoal = await db.trainingGoal.findUniqueOrThrow({ where: { id: goal.id } });
    assert.deepEqual(savedGoal.constraints, { preferredLongRunDays: ["sat"], planAvailability: { paused: false, reminderDate: null } });
    assert.equal(savedGoal.targetDate?.toISOString(), date(60).toISOString());
    await apply(resume);
    assert.equal(await db.trainingPlanVersion.count({ where: { planId: plan.id } }), 2);
    await undo(resume.previewId);
    assert.equal((await context()).pauseReason, "illness");
    const readiness = await db.readinessCheckIn.create({ data: { userId, date: new Date(), illnessOrPain: true } });
    const recoveryReturn = await draft(command({ operation: "resume" }));
    assert.equal(recoveryReturn.after[0].title, "Recovery reset");
    await apply(recoveryReturn);
    assert.deepEqual(await db.readinessCheckIn.findMany({ where: { userId } }), [readiness]);
    await apply(await pause(label(0), label(5)));
    assert.equal((await context()).pauseReason, null);

    // A newly scheduled pause has its own reason and a standard refresh for cancellation.
    const simpleGoal = await db.trainingGoal.create({ data: { userId, type: "eventPreparation", targetDate: date(60), targetDistanceMeters: 21_097.5,
      priority: "normal", maxSessionMinutes: 60 } });
    await db.trainingPlan.update({ where: { id: plan.id }, data: { status: "ended" } });
    const nextPlan = await db.trainingPlan.create({ data: { userId, goalId: simpleGoal.id } });
    await refreshGeneratedPlan(userId);
    const next = (change: object, reason?: string) => ({ ...command(change, reason), planId: nextPlan.id });
    const future = await draft(next({ operation: "pause", fromDate: label(4), reminderDate: null }, "schedule"));
    await apply(future);
    assert.equal((await context()).pauseReason, "schedule");
    const cancel = await draft(next({ operation: "resume", scheduledOnly: true }));
    await apply(cancel);
    const cancelled = await db.trainingPlanVersion.findFirstOrThrow({ where: { planId: nextPlan.id }, orderBy: { versionNumber: "desc" } });
    assert.equal((cancelled.engineDecision as { explicitReturn?: boolean }).explicitReturn, undefined);
    assert.equal((await context()).pauseReason, null);

    // Old pauses without a matching pause command use generic guidance.
    await db.trainingGoal.update({ where: { id: simpleGoal.id }, data: { maxSessionMinutes: 20, constraints: { planAvailability: { paused: true, pausedOn: label(-1) } } } });
    assert.equal((await context()).pauseReason, null);
    const unsupported = await response("preview", 422, next({ operation: "resume" }));
    assert.equal(unsupported.code, "running_schedule_conflict");
    assert.equal((await context()).availability.paused, true);
  } finally {
    await db?.$disconnect();
    await pg.stop();
    if (previousURL === undefined) delete process.env.DATABASE_URL;
    else process.env.DATABASE_URL = previousURL;
    await rm(dir, { recursive: true, force: true });
  }
});
