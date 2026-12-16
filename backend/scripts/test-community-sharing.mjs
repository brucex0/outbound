// Bounded synthetic backend regression; uses a fresh local PostgreSQL only.
import assert from 'node:assert/strict';
import { createHash, generateKeyPairSync } from 'node:crypto';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { spawnSync, spawn } from 'node:child_process';
import EmbeddedPostgres from 'embedded-postgres';
const backend = fileURLToPath(new URL('..', import.meta.url));
const output = await mkdtemp(tmpdir() + '/plainstride-community-');
const port = 28549;
process.env.DATABASE_URL = `postgresql://fixture:fixture@127.0.0.1:${port}/coach?schema=public`;
delete process.env.ABLY_API_KEY;
const pg = new EmbeddedPostgres({ databaseDir: output + '/postgres', user: 'fixture', password: 'fixture', port, persistent: false, onLog: () => {}, onError: m => console.error(String(m).slice(0, 120)) });
let db, server;
const httpPort = 28550;
const origin = `http://127.0.0.1:${httpPort}`;
const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
process.env.AUTH_ACCESS_KEY_ID = 'community-fixture';
process.env.AUTH_ACCESS_PRIVATE_KEY = privateKey.export({ type: 'pkcs8', format: 'pem' });
process.env.AUTH_ACCESS_PUBLIC_KEYS = JSON.stringify({ 'community-fixture': publicKey.export({ type: 'spki', format: 'pem' }) });
process.env.AUTH_ACCEPT_LEGACY_FIREBASE = 'true';
process.env.FIREBASE_PROJECT_ID = 'community-fixture-project';
process.env.NODE_ENV = 'test';
process.env.LIVE_COACH_SERVER_AUDIO_MODE = 'disabled';
try {
  await pg.initialise(); await pg.start();
  const client = pg.getPgClient('postgres', '127.0.0.1'); await client.connect(); await client.query('CREATE DATABASE coach'); await client.end();
  const push = spawnSync(backend + '/node_modules/.bin/prisma', ['db', 'push', '--skip-generate', '--schema', backend + '/prisma/schema.prisma'], { env: process.env, encoding: 'utf8' });
  assert.equal(push.status, 0, push.stderr + push.stdout);
  db = (await import('../dist/services/prisma.js')).getPrismaClient();
  const { issueAccessToken } = await import('../dist/services/accessTokens.js');
  let serverLog = '';
  server = spawn(process.execPath, ['dist/index.js'], { cwd: backend, env: { ...process.env, PORT: String(httpPort) }, stdio: ['ignore', 'pipe', 'pipe'] });
  for (const stream of [server.stdout, server.stderr]) stream.on('data', chunk => { serverLog = (serverLog + chunk).slice(-5000); });
  let ready = false;
  for (let attempt = 0; attempt < 100; attempt++) {
    if (server.exitCode !== null) throw new Error(`API exited: ${serverLog}`);
    try { if ((await fetch(origin + '/health')).ok) { ready = true; break; } } catch {}
    await new Promise(resolve => setTimeout(resolve, 50));
  }
  assert.ok(ready, `API did not start: ${serverLog}`);
  const app = { request: (path, options) => fetch(origin + path, options) };
  const request = async (path, user = 'owner', method = 'GET', body) => {
    const token = issueAccessToken(user, 'fixture-session').token;
    const res = await app.request(path, { method, headers: { Authorization: `Bearer ${token}`, 'content-type': 'application/json' }, ...(body ? { body: JSON.stringify(body) } : {}) });
    return { status: res.status, data: await res.json(), headers: res.headers };
  };
  for (const id of ['owner', 'runner', 'other', 'outsider']) await db.user.create({ data: { id, username: id, displayName: id, calendarTimeZone: 'UTC' } });
  const setup = { name: 'Synthetic Club', visibility: 'unlisted', joinPolicy: 'request', idempotencyKey: 'fixture-create-key' };
  let result = await request('/v1/social/groups/setup', 'owner', 'POST', setup);
  assert.equal(result.status, 201); const id = result.data.id;
  assert.equal(result.data.visibility, 'unlisted'); assert.equal(result.data.joinPolicy, 'request');
  assert.equal((await db.socialGroup.findUnique({ where: { id } })).joinPolicy, 'request');
  assert.equal((await request('/v1/social/groups/setup', 'owner', 'POST', setup)).data.id, id);
  assert.equal((await request('/v1/social/groups/setup', 'runner', 'POST', setup)).status, 409);
  assert.equal((await request('/v1/social/groups/setup', 'owner', 'POST', { name: 'Missing policy' })).status, 400);
  assert.equal((await request(`/v1/social/groups/${id}/share-links`, 'outsider', 'POST', {})).status, 403);
  assert.equal((await app.request(`/v1/social/groups/${id}/share-links`, { method: 'POST' })).status, 401);
  // Legacy community policies already display as approval-required in Group details.
  await db.socialGroup.update({ where: { id }, data: { joinPolicy: 'invite_only' } });
  const shared = await request(`/v1/social/groups/${id}/share-links`, 'owner', 'POST', {});
  assert.equal(shared.status, 201); assert.equal(shared.data.preview.joinPolicy, 'request'); const path = new URL(shared.data.url).pathname;
  const token = path.split('/').at(-1);
  assert.equal((await app.request(path + '/join', { method: 'POST' })).status, 401);
  const versioned = '/v1' + path;
  assert.equal((await request(versioned + '/preview', 'runner')).data.membershipStatus, null);
  assert.equal((await request(versioned + '/preview', 'owner')).data.membershipStatus, 'joined');
  assert.equal((await app.request(versioned + '/preview')).status, 200);
  assert.equal((await app.request(versioned + '/join', { method: 'POST' })).status, 401);
  assert.equal((await app.request(versioned + '/join', { method: 'POST', headers: { Authorization: 'Bearer invalid' } })).status, 401);
  assert.equal((await app.request(path + '/preview', { headers: { Authorization: 'Bearer invalid' } })).status, 401);
  const invalidBearer = await app.request(versioned + '/preview', { headers: { Authorization: 'Bearer invalid' } });
  assert.equal(invalidBearer.status, 401);
  assert.deepEqual(await invalidBearer.json(), { error: 'Invalid auth token.' });
  await new Promise(resolve => setTimeout(resolve, 50));
  assert.match(serverLog, /\[auth\] bearer rejected/);
  assert.ok(!serverLog.includes(token), 'Auth diagnostics must exclude invitation capabilities');
  // Android root and iOS versioned requests share one admission decision.
  assert.equal((await request(versioned + '/join', 'runner', 'POST', {})).data.status, 'pending');
  assert.equal((await request(path + '/preview', 'runner')).data.membershipStatus, 'pending');
  assert.equal((await request(versioned + '/preview', 'runner')).data.membershipStatus, 'pending');
  // Root landing ignores auth and never changes membership.
  assert.equal((await app.request(path, { headers: { Authorization: 'Bearer invalid' } })).status, 200);

  const link = await db.groupInviteLink.findFirst({ where: { groupId: id } });
  assert.equal(link.purpose, 'community_share'); assert.notEqual(link.tokenDigest, token);
  // Old direct-invitation handlers use raw SHA-256 and may still be reachable.
  const legacyDigest = createHash('sha256').update(token).digest('hex');
  assert.notEqual(link.tokenDigest, legacyDigest);
  assert.equal(await db.groupInviteLink.findUnique({ where: { tokenDigest: legacyDigest } }), null);
  const startsAt = new Date(Date.now() + 3600000), endsAt = new Date(Date.now() + 7200000);
  await db.activityEvent.create({ data: { groupId: id, creatorId: 'owner', title: 'First run', startsAt, endsAt, note: 'PRIVATE NOTE', locationName: 'SECRET MEETUP', latitude: 47, longitude: -122, route: { secret: true } } });
  result = await request(path + '/preview'); assert.equal(result.status, 200);
  assert.match(result.headers.get('cache-control'), /no-store/);
  assert.equal(result.data.membershipStatus, 'joined');
  assert.equal((await request(path + '/preview', 'runner')).data.membershipStatus, 'pending');
  const anonymous = await app.request(path + '/preview');
  assert.equal(anonymous.status, 200); assert.equal('membershipStatus' in await anonymous.json(), false);
  assert.equal('membershipStatus' in shared.data.preview, false);
  assert.equal(result.data.nextEvent.activityType, 'running'); assert.equal(result.data.nextEvent.durationMinutes, 60);
  assert.ok(!JSON.stringify(result.data).includes('SECRET')); assert.ok(!JSON.stringify(result.data).includes('PRIVATE'));
  assert.deepEqual(Object.keys(result.data.nextEvent).sort(), ['activityType', 'durationMinutes', 'startsAt', 'title']);
  assert.equal((await request(`/invite/group/${token}/consume`, 'runner', 'POST', {})).status, 401);
  assert.equal((await request(`/invite/group/${token}`, 'runner')).status, 404);
  result = await request(path + '/join', 'runner', 'POST', {}); assert.equal(result.status, 200); assert.equal(result.data.status, 'pending'); assert.equal(result.data.group, undefined);
  assert.equal((await request(path + '/preview', 'runner')).data.membershipStatus, 'pending');
  assert.equal(await db.groupMember.count({ where: { groupId: id, userId: 'runner', status: 'active' } }), 0);
  assert.equal((await request(path + '/join', 'runner', 'POST', {})).data.status, 'pending');
  assert.equal(await db.groupJoinRequest.count({ where: { groupId: id, requesterId: 'runner' } }), 1);
  assert.equal(await db.socialNotification.count({ where: { type: 'groupJoinRequest', recipientId: 'owner' } }), 1);
  await db.socialGroup.update({ where: { id }, data: { joinPolicy: 'open' } });
  result = await request(path + '/join', 'runner', 'POST', {}); assert.equal(result.data.status, 'joined');
  assert.equal((await request(path + '/join', 'runner', 'POST', {})).data.status, 'joined');
  assert.equal((await request(path + '/preview', 'runner')).data.membershipStatus, 'joined');
  assert.equal((await request(`/v1/social/groups/${id}/image`, 'runner', 'PATCH', { base64: 'YWJj', contentType: 'image/png' })).status, 403);
  assert.equal((await request(`/v1/social/groups/${id}/image`, 'owner', 'PATCH', { base64: 'invalid', contentType: 'image/png' })).status, 400);
  const landing = await app.request(path);
  assert.equal(landing.status, 200); assert.match(landing.headers.get('cache-control'), /no-store/);
  assert.match(await landing.text(), /original invitation message/);
  const legacy = await request(`/v1/social/groups/${id}/invite-links`, 'owner', 'POST', {});
  assert.equal(legacy.status, 201);
  assert.equal((await request(`/invite/group/${legacy.data.token}`, 'runner')).status, 200);

  await db.socialBlock.create({ data: { blockerId: 'runner', blockedId: 'other' } });
  assert.equal((await request(path + '/join', 'other', 'POST', {})).status, 409);
  assert.equal((await request(path + '/preview', 'other')).status, 409);
  // Missing signing configuration degrades optional media, preserving core Group reads.
  for (const key of ['AVATAR_STORAGE_BUCKET', 'FIREBASE_PROJECT_ID', 'GOOGLE_CLOUD_PROJECT', 'GCLOUD_PROJECT']) delete process.env[key];
  await db.socialGroup.update({ where: { id }, data: { imageStorageKey: `groups/${id}/image.jpg` } });
  const detailWithoutImage = await request(`/v1/social/groups/${id}`, 'owner');
  assert.equal(detailWithoutImage.status, 200); assert.equal(detailWithoutImage.data.imageUrl, null);
  const directoryWithoutImage = await request('/v1/social/groups', 'owner');
  assert.equal(directoryWithoutImage.status, 200); assert.equal(directoryWithoutImage.data.groups.find(group => group.id === id).imageUrl, null);
  assert.equal((await request(`/v1/social/groups/${id}/share-links`, 'owner', 'POST', {})).status, 201);

  assert.equal((await request(`/v1/social/groups/${id}/share-links`, 'runner', 'POST', {})).status, 403);
  await db.socialGroup.update({ where: { id }, data: { trustPolicy: 'trusted_private', visibility: 'private', joinPolicy: 'invite_only' } });
  assert.equal((await request(`/v1/social/groups/${id}/share-links`, 'owner', 'POST', {})).status, 409);
  assert.equal((await request(path + '/preview')).status, 404);
  assert.equal((await request(path + '/join', 'outsider', 'POST', {})).status, 404);
  await db.socialGroup.update({ where: { id }, data: { trustPolicy: 'community', visibility: 'unlisted', joinPolicy: 'open', memberLimit: 2 } });
  assert.equal((await request(path + '/join', 'outsider', 'POST', {})).status, 409);
  await db.groupInviteLink.update({ where: { id: link.id }, data: { revokedAt: new Date() } });
  assert.equal((await request(path + '/preview')).status, 404);
  assert.equal((await request(path + '/join', 'outsider', 'POST', {})).status, 404);
  await db.groupInviteLink.update({ where: { id: link.id }, data: { revokedAt: null, expiresAt: new Date(0) } });
  assert.equal((await request(path + '/preview')).status, 404);
  await db.groupInviteLink.update({ where: { id: link.id }, data: { expiresAt: null } });
  await db.socialGroup.update({ where: { id }, data: { lifecycle: 'archived' } });
  assert.equal((await request(path + '/preview')).status, 404);
  console.log('Community setup/share: atomic policy, safe projection, no privileged bypass, pending/idempotent admission, notifications, block/capacity, expiry/revocation/archive passed.');
} finally {
  if (server && server.exitCode === null) { server.kill('SIGTERM'); await new Promise(resolve => server.once('exit', resolve)); }
  await db?.$disconnect(); await pg.stop(); await rm(output, { recursive: true, force: true });
}
