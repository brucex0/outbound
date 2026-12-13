// Bounded synthetic integration: never connects to an existing database.
import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import EmbeddedPostgres from 'embedded-postgres';
import { Hono } from 'hono';
if (process.env.DATABASE_URL || process.env.NODE_ENV === 'production' || process.env.K_SERVICE) throw new Error('Fixture requires isolated environment');
const backend = fileURLToPath(new URL('..', import.meta.url));
const dir = mkdtempSync(join(tmpdir(), 'personal-share-retention-'));
const password = randomBytes(24).toString('hex');
const pg = new EmbeddedPostgres({ databaseDir: join(dir, 'postgres'), user: 'fixture', password, port: 28547, persistent: false, onLog: () => {}, onError: () => {} });
let db;
try {
  await pg.initialise(); await pg.start();
  process.env.DATABASE_URL = `postgresql://fixture:${password}@127.0.0.1:28547/postgres?schema=public`;
  delete process.env.ABLY_API_KEY;
  const push = spawnSync(join(backend, 'node_modules/.bin/prisma'), ['db', 'push', '--skip-generate'], { cwd: backend, env: process.env, encoding: 'utf8' });
  assert.equal(push.status, 0, 'production model schema setup');
  db = (await import('../dist/services/prisma.js')).getPrismaClient();
  const { PERSONAL_LIVE_SHARE_RETENTION_MS: day, personalLiveShareSnapshotAvailable: available, personalLiveShareEffectiveEnd: effectiveEnd, purgePersonalLiveShares: purge } = await import('../dist/services/personalLiveShareRetention.js');
  const { default: safety, liveShareViewer } = await import('../dist/routes/safety.js');
  const app = new Hono();
  app.use('*', async (c, next) => { const id = c.req.header('x-fixture-user'); if (id) c.set('auth', { internalUserId: id }); await next(); });
  app.route('/safety', safety);
  // Dormant legacy viewer is mounted only in this fixture to verify its cutoff too.
  app.get('/legacy/:token', liveShareViewer);
  app.route('/activities', (await import('../dist/routes/activities.js')).default);
  const request = (path, user = 'invitee', method = 'GET') => app.request(path, { method, headers: { 'x-fixture-user': user } });
  for (const id of ['owner', 'invitee', 'stranger']) await db.user.create({ data: { id, username: id, displayName: 'Fixture', calendarTimeZone: 'UTC' } });
  const now = new Date(), before = ms => new Date(+now - ms), after = ms => new Date(+now + ms);
  const point = { recordedAt: now.toISOString(), latitude: 47, longitude: -122 };
  const { encodeActivityRoute } = await import('../dist/services/activityRouteCodec.js');
  const workoutRoute = [{ timestamp: now.toISOString(), latitude: 47, longitude: -122 }, { timestamp: after(1000).toISOString(), latitude: 47.001, longitude: -122 }];
  const workout = await db.activity.create({ data: { id: 'workout', userId: 'owner', type: 'running', startedAt: before(2 * day), routeBlob: encodeActivityRoute(workoutRoute), routeMetadata: { version: 1 }, distanceM: 1200 } });
  const seed = async (id, ends) => db.safetyLiveShare.create({ data: { id, userId: 'owner', activityId: workout.id, tokenHash: createHash('sha256').update(id).digest('hex'), startedAt: before(2 * day), lastLocation: point, routePreview: [point], ...ends, recipients: { create: { recipientId: 'invitee' } }, points: { create: { recordedAt: now, latitude: 47, longitude: -122, elapsedSeconds: 1, distanceM: 1 } }, cheers: { create: { senderId: 'invitee', audio: Buffer.from('fixture'), durationMs: 250 } } } });
  await seed('active', { expiresAt: after(day) });
  await seed('recent', { status: 'ended', endedAt: before(day - 60_000), expiresAt: after(day) });
  await seed('boundary', { status: 'ended', endedAt: before(day), expiresAt: after(day) });
  await seed('expired-abandoned', { expiresAt: before(day) });
  await seed('late-end', { status: 'ended', expiresAt: before(day), endedAt: before(60_000) });
  await seed('recent-expiry', { expiresAt: before(60_000) });
  assert.equal(available({ endedAt: before(day - 1), expiresAt: after(day) }, now), true);
  assert.equal(available({ endedAt: before(day), expiresAt: after(day) }, now), false, 'exact 24h boundary');
  assert.equal(available({ endedAt: null, expiresAt: before(day) }, now), false);
  for (const id of ['active', 'recent', 'recent-expiry']) {
    const response = await request(`/safety/live-shares/invited/${id}`);
    assert.equal(response.status, 200); assert.equal(response.headers.get('cache-control'), 'no-store');
    const body = await response.json(); assert.deepEqual(body.lastLocation, point); assert.deepEqual(body.routePreview, [point]);
    if (id === 'recent-expiry') assert.equal(body.status, 'expired');
  }
  for (const id of ['boundary', 'expired-abandoned', 'late-end']) {
    assert.equal((await request(`/safety/live-shares/invited/${id}`)).status, 404, 'cutoff enforced before purge');
    assert.equal((await request(`/legacy/${id}?format=json`)).status, 404);
  }
  assert.equal((await request('/legacy/recent?format=json')).status, 200);
  assert.equal((await request('/safety/live-shares/invited/recent', 'stranger')).status, 404);
  assert.equal((await request('/safety/live-shares/invited/recent', 'owner')).status, 404);
  assert.equal((await request('/safety/live-shares/invited/recent', '')).status, 401);
  const listed = await (await request('/safety/live-shares/invited')).json();
  assert.deepEqual(listed.sessions.map(s => s.id), ['active']);
  await seed('retry-end', { expiresAt: after(day) });
  // End after expiry never moves the effective end, including repeated requests.
  const expiry = (await db.safetyLiveShare.findUnique({ where: { id: 'expired-abandoned' } })).expiresAt;
  assert.equal((await request('/safety/live-shares/expired-abandoned/end', 'owner', 'POST')).status, 200);
  assert.equal(+effectiveEnd(await db.safetyLiveShare.findUnique({ where: { id: 'expired-abandoned' } })), +expiry);
  await Promise.all(Array.from({ length: 3 }, () => request('/safety/live-shares/retry-end/end', 'owner', 'POST')));
  const firstEnd = (await db.safetyLiveShare.findUnique({ where: { id: 'retry-end' } })).endedAt;
  await request('/safety/live-shares/retry-end/end', 'owner', 'POST');
  assert.equal(+(await db.safetyLiveShare.findUnique({ where: { id: 'retry-end' } })).endedAt, +firstEnd);
  const cli = args => spawnSync(process.execPath, ['dist/scripts/purgePersonalLiveShares.js', ...args], { cwd: backend, env: process.env, encoding: 'utf8' });
  const dry = cli(['--dry-run']); assert.equal(dry.status, 0); assert.deepEqual(JSON.parse(dry.stdout), { operation: 'personal_live_share_purge', status: 'ok', dryRun: true, eligibleShares: 3 });
  assert.equal(await db.safetyLiveShare.count(), 7);
  const invalid = cli(['--unexpected']); assert.equal(invalid.status, 1); assert.equal(await db.safetyLiveShare.count(), 7);
  assert.equal((await purge(db, now)).count, 3);
  for (const model of ['safetyLiveSharePoint', 'safetyLiveShareRecipient', 'safetyLiveShareCheer']) assert.equal(await db[model].count(), 4, `${model} cascades`);
  assert.deepEqual((await db.safetyLiveShare.findMany({ select: { id: true } })).map(s => s.id).sort(), ['active', 'recent', 'recent-expiry', 'retry-end']);
  assert.deepEqual(await db.activity.findUnique({ where: { id: workout.id } }), workout, 'complete workout row/route unchanged');
  const saved = await request('/activities/workout', 'owner'); assert.equal(saved.status, 200); const savedBody = await saved.json(); assert.equal(savedBody.id, workout.id); assert.equal(savedBody.route.points.length, 2);
  assert.equal((await request('/safety/live-shares/invited/boundary')).status, 404);
  assert.equal((await purge(db, now)).count, 0, 'repeat safe');
  const repeat = cli([]); assert.equal(repeat.status, 0); assert.equal(JSON.parse(repeat.stdout).purgedShares, 0);
  console.log('PASS personal live share retention: boundary/read authorization, expired and late end, concurrent retry, cascades, unchanged workout/API, dry-run and repeat purge');
} finally {
  await db?.$disconnect(); await pg.stop(); rmSync(dir, { recursive: true, force: true });
}
