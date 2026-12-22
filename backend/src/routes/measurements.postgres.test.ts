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
import sharp from "sharp";
import type { AppEnv, AuthContext } from "../types/hono.js";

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

const weightPath = "/v1/weigh-ins";
const stagePath = "/v1/media/measurement-photos";
const equipmentPath = "/v1/media/equipment-display";
const owners = ["measurement-owner", "measurement-other"] as const;
const [owner, other] = owners;

// This suite applies the committed SQL for these tables to disposable Postgres before exercising HTTP and the FKs.
test("private weigh-in and equipment photo lifecycle", { timeout: 120_000 }, async t => {
  const dir = await mkdtemp(join(tmpdir(), "plainstride-measurements-"));
  const port = await freePort();
  const pg = new EmbeddedPostgres({ databaseDir: join(dir, "pg"), user: "postgres", password: "fixture-only", port,
    persistent: false, onLog: () => {}, onError: () => {} });
  const previousURL = process.env.DATABASE_URL;
  let db: ReturnType<typeof import("../services/prisma.js")["getPrismaClient"]> | undefined;
  try {
    await pg.initialise();
    await pg.start();
    await pg.createDatabase("measurements");
    process.env.DATABASE_URL = `postgresql://postgres:fixture-only@127.0.0.1:${port}/measurements`;
    const prisma = "node_modules/.bin/prisma";
    execFileSync(prisma, ["db", "push", "--skip-generate"], { env: process.env, stdio: "pipe" });
    const dbClient = (await import("../services/prisma.js")).getPrismaClient();
    db = dbClient;
    await dbClient.$executeRaw`DROP TABLE "MeasurementPhoto", "WeighIn"`;
    execFileSync(prisma, ["db", "execute", "--schema", "prisma/schema.prisma", "--file",
      "prisma/migrations/20261221180000_private_weight_tracking/migration.sql"], { env: process.env, stdio: "pipe" });

    await dbClient.user.createMany({ data: owners.map(id => ({ id, username: id, displayName: "Fixture Runner", calendarTimeZone: "America/Los_Angeles" })) });
    const { weighIns, measurementPhotos, equipmentDisplay } = await import("./measurements.js");
    const activities = (await import("./activities.js")).default;
    const social = (await import("./social.js")).default;
    const media = (await import("./media.js")).default;
    const { purgeExpiredMeasurementPhotos } = await import("../services/measurementPhotos.js");
    const app = new Hono<AppEnv>();
    app.use("*", async (c, next) => {
      const user = c.req.header("X-Fixture-User");
      c.set("auth", user ? { internalUserId: user } as AuthContext : null);
      await next();
    });
    app.route(weightPath, weighIns);
    app.route(stagePath, measurementPhotos);
    app.route(equipmentPath, equipmentDisplay);
    app.route("/v1/activities", activities);
    app.route("/v1/social", social);
    app.route("/v1/media", media);
    const request = async (method: string, path: string, body?: object, user: string | null = owner, revision?: number) => app.request(path, {
      method,
      headers: { ...(user ? { "X-Fixture-User": user } : {}), ...(revision !== undefined ? { "If-Match": `"${revision}"` } : {}),
        ...(body ? { "Content-Type": "application/json" } : {}) },
      ...(body ? { body: JSON.stringify(body) } : {}),
    });
    const status = async (response: Promise<Response>, expected: number, code?: string) => {
      const result = await response;
      assert.equal(result.status, expected, await result.clone().text());
      if (code) assert.equal((await result.clone().json()).code, code);
      return result;
    };
    const jpeg = await sharp({ create: { width: 64, height: 96, channels: 3, background: "#aabbcc" } })
      .withMetadata({ orientation: 6 }).jpeg().toBuffer();
    const secondJpeg = await sharp({ create: { width: 96, height: 64, channels: 3, background: "#334455" } }).jpeg().toBuffer();
    const stage = (id: string, purpose: string, bytes = jpeg, user: string = owner) => request("POST", stagePath,
      { clientPhotoId: id, purpose, base64: bytes.toString("base64") }, user);
    const day = (id: string, measuredOn: string, photoUploadId?: string) => ({ id, measuredOn, weightGrams: 67_000, photoUploadId });

    await t.test("authenticated, idempotent staging accepts only bounded JPEGs and keeps photos private", async () => {
      const missingAuth = await status(request("GET", weightPath, undefined, null), 401);
      assert.equal(missingAuth.headers.get("Cache-Control"), "private, no-store");
      const id = randomUUID();
      const png = await sharp(jpeg).png().toBuffer();
      await status(stage(id, "scale_reading", png), 415, "unsupported_image");
      await status(stage(id, "scale_reading", Buffer.from([0xff, 0xd8, 0xff, 0xd9])), 400, "invalid_image");
      await status(stage(id, "scale_reading", Buffer.alloc(4 * 1024 * 1024 + 1)), 413, "image_too_large");
      await status(request("POST", stagePath, { clientPhotoId: id, purpose: "scale_reading", base64: "ab/=junk" }), 400, "invalid_image");
      assert.deepEqual(await (await status(stage(id, "scale_reading"), 200)).json(), { photoId: id });
      assert.deepEqual(await (await status(stage(id.toUpperCase(), "scale_reading"), 200)).json(), { photoId: id });
      await status(stage(id, "equipment_display"), 409, "measurement_photo_id_conflict");
      await status(stage(id, "scale_reading", secondJpeg), 409, "measurement_photo_id_conflict");
      await status(stage(id, "equipment_display", secondJpeg, other), 200);
      await status(request("GET", `${weightPath}/${id}/photo`), 404, "measurement_photo_not_found");
      assert.equal(await dbClient.measurementPhoto.count({ where: { id } }), 2);
    });

    await t.test("date, retry and revision conflicts preserve one entry per day and paginate without duplicates", async () => {
      await status(request("POST", weightPath, day(randomUUID(), "2026-02-30")), 400, "invalid_request");
      await status(request("POST", weightPath, day(randomUUID(), "0000-01-01")), 400, "invalid_request");
      await status(request("POST", weightPath, { ...day(randomUUID(), "2026-03-07"), weightGrams: 0 }), 400);
      const id = randomUUID();
      const rival = randomUUID();
      const sameDay = await Promise.all([request("POST", weightPath, day(id, "2026-03-08")),
        request("POST", weightPath, day(rival, "2026-03-08"))]);
      assert.deepEqual(sameDay.map(r => r.status).sort(), [201, 409]);
      assert.equal((await sameDay.find(r => r.status === 409)!.json()).code, "day_conflict");
      const saved = await sameDay.find(r => r.status === 201)!.json();
      assert.deepEqual(saved, { id: saved.id, measuredOn: "2026-03-08", weightGrams: 67000, revision: 1, hasPhoto: false });
      await status(request("POST", weightPath, day(saved.id, "2026-03-08")), 200);
      await status(request("POST", weightPath, { ...day(saved.id, "2026-03-08"), weightGrams: 67001 }), 409, "weigh_in_create_conflict");
      await status(request("POST", weightPath, day(saved.id, "2026-03-10")), 409, "weigh_in_create_conflict");
      assert.deepEqual(await (await status(request("GET", `${weightPath}/${saved.id}`), 200)).json(), saved);
      await status(request("GET", `${weightPath}/${saved.id}`, undefined, other), 404, "weigh_in_not_found");
      await status(request("POST", weightPath, day(randomUUID(), "2026-03-08"), other), 201);
      await status(request("POST", weightPath, day(randomUUID(), "2026-03-07")), 201);
      await status(request("POST", weightPath, day(randomUUID(), "2026-03-09")), 201);
      const list = await status(request("GET", `${weightPath}?from=2026-03-07&to=2026-03-09&limit=1`), 200);
      assert.deepEqual(await list.json(), { entries: [saved], nextBefore: "2026-03-08" });
      const next = await (await status(request("GET", `${weightPath}?from=2026-03-07&before=2026-03-08`), 200)).json();
      assert.equal(next.entries.length, 1);
      assert.equal(next.entries[0].measuredOn, "2026-03-07");
      assert.equal(next.nextBefore, null);
      const rowPath = `${weightPath}/${saved.id}`;
      await status(request("PATCH", rowPath, { weightGrams: 67001 }, other, 1), 404, "weigh_in_not_found");
      await status(request("PATCH", rowPath, { weightGrams: 67001 }), 428, "weigh_in_revision_required");
      const conflict = await status(request("PATCH", rowPath, { measuredOn: "2026-03-07" }, owner, 1), 409, "day_conflict");
      assert.equal(conflict.headers.get("Cache-Control"), "private, no-store");
      const edits = await Promise.all([request("PATCH", rowPath, { weightGrams: 67100 }, owner, 1),
        request("PATCH", rowPath, { weightGrams: 67200 }, owner, 1)]);
      assert.deepEqual(edits.map(r => r.status).sort(), [200, 412]);
      assert.equal(edits.find(r => r.status === 200)!.headers.get("ETag"), '"2"');
      await status(request("DELETE", rowPath, undefined, owner, 1), 412, "weigh_in_stale_revision");
      await status(request("DELETE", rowPath, undefined, owner, 2), 204);
      await status(request("POST", weightPath, day(saved.id, "2026-03-08")), 404, "weigh_in_not_found");
      assert.equal((await dbClient.weighIn.findUniqueOrThrow({ where: { userId_id: { userId: owner, id: saved.id } } })).weightGrams, null);
      await status(request("POST", weightPath, day(randomUUID(), "2026-03-08")), 201);
    });

    await t.test("scale attachments bind exactly once, roll back failed replacement, then delete bytes", async () => {
      const id = randomUUID();
      const date = "2026-04-03";
      const first = randomUUID();
      const wrongPurpose = randomUUID();
      const otherUpload = randomUUID();
      const expired = randomUUID();
      await status(stage(first, "scale_reading"), 200);
      await status(stage(wrongPurpose, "equipment_display"), 200);
      await status(stage(otherUpload, "scale_reading", jpeg, other), 200);
      await status(stage(expired, "scale_reading"), 200);
      await dbClient.measurementPhoto.update({ where: { userId_id: { userId: owner, id: expired } }, data: { expiresAt: new Date(0) } });
      for (const upload of [wrongPurpose, otherUpload, expired]) {
        await status(request("POST", weightPath, day(id, date, upload)), 404, "measurement_photo_not_found");
      }
      assert.equal(await dbClient.weighIn.count({ where: { id } }), 0);
      assert.equal(await purgeExpiredMeasurementPhotos(dbClient), 1);
      const create = await status(request("POST", weightPath, day(id, date, first)), 201);
      assert.equal((await create.json()).hasPhoto, true);
      await status(request("POST", weightPath, day(randomUUID(), "2026-04-04", first)), 404);
      const rowPath = `${weightPath}/${id}`;
      const photoPath = `${rowPath}/photo`;
      const photo = await status(request("GET", photoPath), 200);
      assert.equal(photo.headers.get("Cache-Control"), "private, no-store");
      assert.equal(photo.headers.get("Content-Type"), "image/jpeg");
      const meta = await sharp(Buffer.from(await photo.arrayBuffer())).metadata();
      assert.deepEqual([meta.width, meta.height], [96, 64]);
      assert.equal(meta.exif, undefined);
      assert.equal(meta.icc, undefined);
      await status(request("GET", photoPath, undefined, other), 404);
      await status(request("PATCH", rowPath, { photoUploadId: wrongPurpose }, owner, 1), 404);
      await status(request("GET", photoPath), 200);
      const second = randomUUID();
      await status(stage(second, "scale_reading", secondJpeg), 200);
      await status(request("PATCH", rowPath, { photoUploadId: second }, owner, 1), 200);
      assert.equal(await dbClient.measurementPhoto.count({ where: { userId: owner, id: first } }), 0);
      await status(request("PATCH", rowPath, { photoUploadId: null }, owner, 2), 200);
      await status(request("GET", photoPath), 404);
      assert.equal(await dbClient.measurementPhoto.count({ where: { userId: owner, id: second } }), 0);
      await status(stage(second, "scale_reading", secondJpeg), 200);
      await status(request("PATCH", rowPath, { photoUploadId: second }, owner, 3), 200);
      await status(request("DELETE", rowPath, undefined, owner, 4), 204);
      assert.equal(await dbClient.measurementPhoto.count({ where: { userId: owner, id: second } }), 0);
    });

    await t.test("equipment evidence is private, supports both identifiers, and follows activity/account deletion", async () => {
      const stamp = "2026-04-09T10:00:00.000Z";
      const clientActivityId = randomUUID().toUpperCase();
      const indoor = await dbClient.activity.create({ data: { userId: owner, clientActivityId, type: "running", startedAt: new Date(stamp), distanceM: 2321,
        clientData: { indoor: { isIndoor: true, correctedTotals: { distance: { value: 2321, source: "onDeviceScan", editedAt: stamp } } },
          manualEdits: { editedAt: stamp, editedFields: ["distance"] } } } });
      await dbClient.post.create({ data: { userId: owner, activityId: indoor.id, visibility: "public" } });
      const outdoor = await dbClient.activity.create({ data: { userId: owner, type: "running", startedAt: new Date(stamp) } });
      const equip = randomUUID();
      const scale = randomUUID();
      const target = `${equipmentPath}/${clientActivityId.toLowerCase()}`;
      await status(stage(equip, "equipment_display"), 200);
      await status(stage(scale, "scale_reading"), 200);
      await status(request("GET", target), 404);
      await status(request("PUT", `${equipmentPath}/${outdoor.id}`, { photoUploadId: equip }), 409, "equipment_photo_ineligible");
      await status(request("PUT", target, { photoUploadId: equip }, other), 404, "activity_not_found");
      await status(request("PUT", target, { photoUploadId: scale }), 404, "measurement_photo_not_found");
      await dbClient.activity.update({ where: { id: indoor.id }, data: {
        title: "Renamed indoor workout",
        clientData: { indoor: { isIndoor: true, correctedTotals: { distance: { value: 2321, source: "onDeviceScan", editedAt: stamp } } },
          manualEdits: { editedAt: stamp, editedFields: ["title"] } },
      } });
      await status(request("PUT", target, { photoUploadId: equip }), 204);
      await status(request("PUT", `${equipmentPath}/${indoor.id}`, { photoUploadId: equip }), 204);
      await status(request("GET", target), 200);
      await status(request("GET", `${equipmentPath}/${indoor.id}`, undefined, other), 404);
      await status(request("GET", `/v1/media/activity-photos/${equip}/content`, undefined, other), 404);
      const activity = await (await status(request("GET", `/v1/activities/${indoor.id}`), 200)).json();
      assert.deepEqual(activity.photos, []);
      assert.equal(activity.equipmentPhoto, undefined);
      assert.ok(!JSON.stringify(activity).includes(equip));
      const socialPosts = await status(request("GET", `/v1/social/posts?userId=${owner}`), 200);
      assert.ok(!(await socialPosts.text()).includes(equip));
      await status(request("PUT", target, { photoUploadId: null }), 204);
      assert.equal(await dbClient.measurementPhoto.count({ where: { id: equip } }), 0);
      await status(stage(equip, "equipment_display"), 200);
      await status(request("PUT", target, { photoUploadId: equip }), 204);
      await status(request("DELETE", `/v1/activities/${indoor.id}`), 200);
      await status(request("GET", target), 404);
      assert.equal(await dbClient.measurementPhoto.count({ where: { id: equip } }), 0);
      await dbClient.user.delete({ where: { id: owner } });
      assert.equal(await dbClient.measurementPhoto.count({ where: { userId: owner } }), 0);
      assert.equal(await dbClient.weighIn.count({ where: { userId: owner } }), 0);
      assert.ok(await dbClient.measurementPhoto.count({ where: { userId: other } }) > 0);
      assert.equal(await dbClient.weighIn.count({ where: { userId: other } }), 1);
    });
  } finally {
    await db?.$disconnect();
    await pg.stop().catch(() => {});
    await rm(dir, { recursive: true, force: true });
    if (previousURL === undefined) delete process.env.DATABASE_URL;
    else process.env.DATABASE_URL = previousURL;
  }
});
