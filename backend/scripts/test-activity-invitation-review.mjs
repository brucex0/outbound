// Exercise the invitation HTTP contract against a disposable local database.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import EmbeddedPostgres from 'embedded-postgres';
import { Hono } from 'hono';

if (process.env.DATABASE_URL || process.env.K_SERVICE || process.env.NODE_ENV === 'production') {
  throw new Error('Invitation review fixture requires an isolated environment');
}
const backend = fileURLToPath(new URL('..', import.meta.url));
const directory = await mkdtemp(join(tmpdir(), 'activity-invitation-review-'));
const port = 28549;
const password = randomBytes(24).toString('hex');
const pg = new EmbeddedPostgres({ databaseDir: join(directory, 'postgres'), user: 'fixture', password, port, persistent: false, onLog: () => {}, onError: () => {} });
let db;
try {
  await pg.initialise();
  await pg.start();
  process.env.DATABASE_URL = `postgresql://fixture:${password}@127.0.0.1:${port}/postgres?schema=public`;
  const push = spawnSync(join(backend, 'node_modules/.bin/prisma'), ['db', 'push', '--skip-generate'], { cwd: backend, env: process.env, encoding: 'utf8' });
  assert.equal(push.status, 0, push.stderr);
  db = (await import('../dist/services/prisma.js')).getPrismaClient();
  const app = new Hono();
  app.use('*', async (c, next) => {
    const id = c.req.header('x-fixture-user');
    if (id) c.set('auth', { internalUserId: id });
    await next();
  });
  app.route('/social', (await import('../dist/routes/social.js')).default);
  const request = (suffix, user = 'viewer', method = 'GET') => app.request(`/social/invitations/token/${suffix}`, {
    method, headers: { 'x-fixture-user': user },
  });
  for (const id of ['organizer', 'inviter', 'viewer', 'runner', 'blocked', 'former']) {
    await db.user.create({ data: { id, username: id, displayName: `Fixture ${id}` } });
  }
  const startsAt = new Date(Date.now() + 3_600_000);
  const endsAt = new Date(startsAt.getTime() + 3_600_000);
  const expiresAt = new Date(endsAt.getTime() + 3_600_000);
  const group = await db.socialGroup.create({ data: { name: 'Saturday Striders', normalizedName: 'saturday striders', city: 'Maplewood' } });
  await db.groupMember.createMany({ data: ['organizer', 'inviter', 'viewer'].map(userId => ({ groupId: group.id, userId, displayNameSnapshot: userId })) });
  await db.activityEvent.create({ data: {
    id: 'planned', title: 'River loop', creatorId: 'organizer', groupId: group.id, activityType: 'running', startsAt, endsAt,
    locationName: 'Fixture meetup gate', latitude: 47, longitude: -122, note: 'Keep the hills easy.', route: { fixture: true },
    options: { create: { label: 'Easy loop', distanceMeters: 7000, paceMinSeconds: 355, paceMaxSeconds: 390 } },
    participants: { create: { userId: 'organizer', status: 'going' } },
  } });
  await db.activityEvent.create({ data: {
    id: 'now', title: 'Run together', kind: 'adhoc', status: 'active', creatorId: 'organizer', visibility: 'private', activityType: 'running',
    startsAt: new Date(Date.now() - 30_000), endsAt, locationName: 'Fixture private meetup', note: 'Private room note',
    participants: { create: [
      { userId: 'organizer', status: 'going' }, { userId: 'runner', status: 'participating' },
      { userId: 'blocked', status: 'going' }, { userId: 'former', status: 'left' },
    ] },
  } });
  const invite = (token, activityEventId, recipientId = null, expiry = expiresAt) => db.invitation.create({ data: {
    senderId: 'inviter', activityEventId, recipientId, kind: 'activityEvent', expiresAt: expiry,
    tokenHash: createHash('sha256').update(token).digest('hex'), shareToken: recipientId ? null : token,
  } });
  const targeted = await invite('targeted', 'planned', 'viewer');
  await invite('reusable', 'now');
  await invite('planned-qr', 'planned');
  await invite('expired', 'now', null, new Date(Date.now() - 1));
  await db.socialBlock.create({ data: { blockerId: 'viewer', blockedId: 'blocked' } });

  assert.deepEqual(await (await request('reusable')).json(), { kind: 'adhoc' });
  const publicReview = await request('reusable?review=true');
  assert.equal(publicReview.status, 200);
  assert.equal(publicReview.headers.get('cache-control'), 'private, no-store');
  const { kind, review } = await publicReview.json();
  assert.equal(kind, 'adhoc');
  assert.equal(review.inviter.displayName, 'Fixture inviter');
  assert.equal(review.organizer.displayName, 'Fixture organizer');
  assert.equal(review.title, 'Run together');
  assert.equal(review.participantCount, 2);
  assert.equal(review.expiresAt, endsAt.toISOString());
  assert.equal(review.meetupName, null);
  assert.equal(review.note, null);
  for (const privateField of ['participants', 'route', 'latitude', 'longitude', 'lastLocation', 'shareToken']) {
    assert.equal(Object.hasOwn(review, privateField), false);
  }

  const privateReview = await request('targeted?review=true');
  assert.equal(privateReview.status, 200);
  const planned = (await privateReview.json()).review;
  assert.equal(planned.groupName, 'Saturday Striders');
  assert.equal(planned.meetupName, 'Fixture meetup gate');
  assert.equal(planned.note, 'Keep the hills easy.');
  assert.deepEqual(planned.options, [{ label: 'Easy loop', distanceMeters: 7000, paceMinSeconds: 355, paceMaxSeconds: 390 }]);
  assert.equal((await (await request('planned-qr?review=true')).json()).review.meetupName, 'Maplewood');
  assert.equal((await request('targeted?review=true', 'organizer')).status, 404);
  assert.equal((await request('reusable?review=true', '')).status, 401);
  assert.equal((await request('expired?review=true')).status, 404);
  assert.equal((await db.invitation.findUniqueOrThrow({ where: { id: targeted.id } })).status, 'pending');
  assert.equal(await db.activityEventParticipant.count({ where: { userId: 'viewer' } }), 0);

  await db.socialGroup.update({ where: { id: group.id }, data: { lifecycle: 'archived' } });
  assert.equal((await request('targeted?review=true')).status, 404);
  await db.socialBlock.create({ data: { blockerId: 'inviter', blockedId: 'viewer' } });
  assert.equal((await request('reusable?review=true')).status, 404);
  await db.socialBlock.deleteMany({ where: { blockerId: 'inviter', blockedId: 'viewer' } });
  const accepted = await request('reusable/accept', 'viewer', 'POST');
  assert.equal(accepted.status, 200);
  assert.equal(await db.activityEventParticipant.count({ where: { userId: 'viewer', activityEventId: 'now', status: 'going' } }), 1);
  assert.equal(await db.liveGroupSession.count(), 0);
  assert.equal(await db.liveGroupParticipant.count(), 0);
  console.log('PASS invitation review projection, visibility, non-mutation and accept-only location separation');
} finally {
  await db?.$disconnect();
  await pg.stop();
  await rm(directory, { recursive: true, force: true });
}
