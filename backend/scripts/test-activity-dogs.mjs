import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import EmbeddedPostgres from "embedded-postgres";
import { Hono } from "hono";
import sharp from "sharp";

if (process.env.DATABASE_URL || process.env.NODE_ENV === "production" || process.env.K_SERVICE) {
  throw new Error("Fixture requires an isolated environment.");
}
const backendDir = fileURLToPath(new URL("..", import.meta.url));
const dir = mkdtempSync(join(tmpdir(), "outbound-dog-companion-"));
const password = randomBytes(24).toString("hex");
const port = 54367;
const postgres = new EmbeddedPostgres({
  databaseDir: join(dir, "pg"), user: "fixture", password, port, persistent: false,
  onLog: () => {}, onError: () => {},
});
let db;
try {
  await postgres.initialise();
  await postgres.start();
  process.env.DATABASE_URL = `postgresql://fixture:${password}@127.0.0.1:${port}/postgres?schema=public`;
  const setup = spawnSync(join(backendDir, "node_modules/.bin/prisma"), ["db", "push", "--skip-generate"],
    { cwd: backendDir, env: process.env, encoding: "utf8" });
  assert.equal(setup.status, 0, "isolated schema setup");
  const { getPrismaClient } = await import("../dist/services/prisma.js");
  const { default: activities } = await import("../dist/routes/activities.js");
  const { default: dogs } = await import("../dist/routes/dogs.js");
  const { default: social } = await import("../dist/routes/social.js");
  db = getPrismaClient();
  await db.$executeRaw`DROP TABLE "DogPhoto", "ActivityDog", "Dog"`;
  for (const folder of ["20261215060000_dogs", "20261216090000_dog_photos"]) {
    const migration = spawnSync(join(backendDir, "node_modules/.bin/prisma"), [
      "db", "execute", "--schema", "prisma/schema.prisma",
      "--file", `prisma/migrations/${folder}/migration.sql`,
    ], { cwd: backendDir, env: process.env, encoding: "utf8" });
    assert.equal(migration.status, 0, `additive migration ${folder}`);
  }
  for (const id of ["owner", "connected", "stranger", "photographer"]) {
    await db.user.create({ data: { id, username: id, displayName: id, calendarTimeZone: "UTC" } });
  }
  await db.connection.create({ data: { requesterId: "owner", addresseeId: "connected", status: "accepted" } });

  const app = new Hono();
  app.use("*", async (c, next) => {
    c.set("auth", { internalUserId: c.req.header("X-Fixture-User") ?? "owner" });
    await next();
  });
  app.route("/activities", activities);
  app.route("/dogs", dogs);
  app.route("/social", social);
  const request = async (path, { user = "owner", body, method = body === undefined ? "GET" : "POST" } = {}) => {
    const response = await app.request(path, {
      method,
      headers: { "X-Fixture-User": user, "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });
    return { status: response.status, data: response.status === 204 ? undefined : await response.json() };
  };
  const profile = (id, name, user) => request(`/dogs/${id}`, { method: "PUT", body: { name }, user });
  const mochi = { id: randomUUID(), name: "Mochi 🐕" };
  const bean = { id: randomUUID(), name: "Bean" };
  const other = { id: randomUUID(), name: "Ollie" };
  for (const invalid of [" ", "x".repeat(41), "Mochi\nTwo", "Mochi\u202ETwo"]) {
    assert.equal((await profile(mochi.id, invalid)).status, 400);
  }
  assert.deepEqual((await profile(mochi.id.toUpperCase(), `  ${mochi.name}  `)).data, mochi);
  assert.deepEqual((await profile(mochi.id, mochi.name)).data, mochi);
  assert.deepEqual((await profile(bean.id, bean.name)).data, bean);
  assert.deepEqual((await profile(other.id, other.name, "stranger")).data, other);
  assert.equal((await profile(mochi.id, "Other owner", "stranger")).status, 409);
  assert.deepEqual((await request("/dogs", { user: "stranger" })).data.dogs, [other]);
  await request(`/dogs/${mochi.id}`, { method: "DELETE", user: "stranger" });
  assert.deepEqual((await request("/dogs")).data.dogs, [mochi, bean]);

  const draft = {
    clientActivityId: randomUUID(), type: "walking", title: "Morning walk",
    startedAt: new Date().toISOString(), durationSecs: 1200, distanceM: 1400,
    companionType: "dog", clientUpdatedAt: "2030-01-01T00:00:00.000Z",
  };
  assert.equal((await request("/activities", {
    body: { ...draft, companionType: null, dogs: [mochi] },
  })).status, 400);
  assert.equal((await request("/activities", {
    body: { ...draft, dogs: [mochi, { ...mochi, id: mochi.id.toUpperCase() }] },
  })).status, 400);
  assert.equal((await request("/activities", { body: { ...draft, dogs: [mochi, other] } })).status, 409);
  assert.equal(await db.activity.count(), 0, "failed association rolls back the outing and post");
  assert.equal(await db.post.count(), 0);

  const expectedDogs = [mochi, bean].sort((a, b) => a.id.localeCompare(b.id));
  const saved = await request("/activities", { body: { ...draft, dogs: [bean, mochi] } });
  assert.equal(saved.status, 201);
  const activityID = saved.data.id;
  const readDogSnapshots = async () => (await request(`/activities/${activityID}`)).data.dogs;
  assert.equal((await profile(mochi.id, "Momo")).status, 200);
  assert.equal((await request(`/dogs/${bean.id}`, { method: "DELETE" })).status, 204);
  assert.deepEqual((await request("/dogs")).data.dogs, [{ id: mochi.id, name: "Momo" }]);
  const recent = await request("/activities");
  assert.deepEqual(recent.data.activities[0].dogs, expectedDogs);
  assert.equal(recent.data.activities[0].title, draft.title);
  assert.equal((await request(`/activities/${activityID}`, { user: "stranger" })).status, 404);
  const visible = await request("/social/posts", { user: "connected" });
  assert.deepEqual(visible.data.posts[0].activity.dogs, expectedDogs);
  assert.equal(visible.data.posts[0].activity.dogLinks, undefined);
  assert.equal(visible.data.posts[0].activity.clientData, undefined);
  assert.equal((await request("/social/posts", { user: "stranger" })).data.posts.length, 0);

  const legacyEdit = { ...draft, title: "Edited title", companionType: undefined, clientUpdatedAt: "2030-01-02T00:00:00.000Z" };
  assert.equal((await request("/activities", { body: legacyEdit })).status, 200);
  assert.deepEqual(await readDogSnapshots(), expectedDogs);
  assert.equal((await request("/activities", {
    body: { ...draft, dogs: [{ ...mochi, name: "Momo" }, bean], clientUpdatedAt: "2030-01-03T00:00:00.000Z" },
  })).status, 200);
  assert.deepEqual(await readDogSnapshots(), expectedDogs);
  assert.equal((await request("/activities", { body: { ...draft, dogs: [] } })).status, 200);
  assert.deepEqual(await readDogSnapshots(), expectedDogs, "older retries cannot clear links");
  assert.equal((await request("/activities", {
    body: { ...legacyEdit, companionType: null, clientUpdatedAt: "2030-01-04T00:00:00.000Z" },
  })).status, 200);
  assert.deepEqual(await readDogSnapshots(), []);

  const owner = "photographer";
  const dogId = randomUUID();
  const dogPath = `/dogs/${dogId}`;
  const photoPath = `${dogPath}/photo`;
  const savePhoto = (name, photoBase64, user = owner) =>
    request(dogPath, { method: "PUT", body: { name, photoBase64 }, user });
  const readPhoto = user => app.request(photoPath, { headers: { "X-Fixture-User": user } });
  const source = sharp({ create: { width: 24, height: 16, channels: 3, background: "red" } });
  const jpeg = (await source.clone().jpeg().withMetadata({ orientation: 6 }).toBuffer()).toString("base64");
  const png = (await source.clone().png().toBuffer()).toString("base64");
  const tooWide = (await sharp({ create: { width: 513, height: 1, channels: 3, background: "red" } })
    .jpeg().toBuffer()).toString("base64");
  assert.deepEqual((await request("/dogs", { user: owner })).data, { dogs: [], hasCreatedDog: false });
  for (const invalid of ["bad base64", png, tooWide]) {
    assert.equal((await savePhoto("Poppy", invalid)).status, 400);
    assert.equal(await db.dog.count({ where: { id: dogId } }), 0, "invalid photo rolls back profile creation");
  }
  assert.equal((await savePhoto("Poppy", "A".repeat(360_000))).status, 413);
  assert.equal((await savePhoto(undefined, undefined)).status, 400);
  assert.equal((await savePhoto(undefined, jpeg)).status, 409, "a photo-only request cannot create a dog");
  const firstSave = await savePhoto("Poppy", jpeg);
  assert.equal(firstSave.status, 200);
  const { photoRevision } = firstSave.data;
  assert.match(photoRevision, /^[0-9a-f]{64}$/);
  assert.equal((await savePhoto("Poppy", jpeg)).data.photoRevision, photoRevision, "same photo save is safe to retry");
  assert.equal((await savePhoto("Poppy", jpeg, "stranger")).status, 409);
  assert.equal((await readPhoto("stranger")).status, 404);
  const download = await readPhoto(owner);
  assert.equal(download.status, 200);
  assert.equal(download.headers.get("Content-Type"), "image/jpeg");
  assert.equal(download.headers.get("Cache-Control"), "private, no-store");
  assert.equal(download.headers.get("ETag"), `"${photoRevision}"`);
  const metadata = await sharp(Buffer.from(await download.arrayBuffer())).metadata();
  assert.deepEqual({ width: metadata.width, height: metadata.height }, { width: 16, height: 24 });
  assert.equal(metadata.exif, undefined, "orientation is applied and source EXIF is removed");
  const renamed = await savePhoto("Pops", undefined);
  assert.deepEqual(renamed.data, { id: dogId, name: "Pops", photoRevision });
  assert.deepEqual((await request("/dogs", { user: owner })).data, { dogs: [renamed.data], hasCreatedDog: true });
  assert.deepEqual((await savePhoto(undefined, null)).data, { id: dogId, name: "Pops" });
  assert.equal((await readPhoto(owner)).status, 404);
  assert.deepEqual((await savePhoto(undefined, jpeg)).data, { id: dogId, name: "Pops", photoRevision });
  assert.equal((await request(dogPath, { method: "DELETE", user: owner })).status, 204);
  assert.equal((await readPhoto(owner)).status, 404);
  assert.equal(await db.dogPhoto.count({ where: { dogId } }), 0);
  assert.deepEqual((await request("/dogs", { user: owner })).data, { dogs: [], hasCreatedDog: true });

  console.info("Dog regression passed: first creation, ownership, private photos, historical snapshots, and Social visibility.");
} finally {
  if (db) await db.$disconnect();
  await postgres.stop();
  rmSync(dir, { recursive: true, force: true });
}
