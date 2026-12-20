// Focused run-board HTTP and database checks with fixture-only browser cookie jars.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtemp, rm } from 'node:fs/promises';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import EmbeddedPostgres from 'embedded-postgres';
import { Hono } from 'hono';
import { cors } from 'hono/cors';

const origin = 'https://run.plainstride.ai';
const backend = fileURLToPath(new URL('..', import.meta.url));
const directory = await mkdtemp(`${tmpdir()}/plainstride-run-board-`);
const listener = createServer();
await new Promise(resolve => listener.listen(0, '127.0.0.1', resolve));
const { port } = listener.address();
await new Promise((resolve, reject) => listener.close(error => error ? reject(error) : resolve()));
process.env.DATABASE_URL = `postgresql://fixture:fixture@127.0.0.1:${port}/board?schema=public`;
const postgres = new EmbeddedPostgres({ databaseDir: `${directory}/pg`, port, user: 'fixture', password: 'fixture', persistent: false, onLog: () => {} });
let db;
let ip = 0;
const status = async (responsePromise, expected) => {
  const response = await responsePromise;
  assert.equal(response.status, expected, await response.clone().text());
  return response;
};
const runner = (name, distance = '', pace = '', unit = 'mi') => ({ name, distance, pace, unit });
const boardPath = token => `/rsvp/${token}`;

try {
  await postgres.initialise();
  await postgres.start();
  const databaseAdmin = postgres.getPgClient('postgres', '127.0.0.1');
  await databaseAdmin.connect();
  await databaseAdmin.query('CREATE DATABASE board');
  await databaseAdmin.end();
  const push = spawnSync(`${backend}/node_modules/.bin/prisma`, ['db', 'push', '--skip-generate', '--schema', `${backend}/prisma/schema.prisma`], { env: process.env, encoding: 'utf8' });
  assert.equal(push.status, 0, push.stderr + push.stdout);
  db = (await import('../dist/services/prisma.js')).getPrismaClient();
  const { runBoard } = await import('../dist/routes/runBoard.js');
  const { default: invites } = await import('../dist/routes/invites.js');
  const { guestPublic } = await import('../dist/routes/weeklyRunGuests.js');
  const { default: social } = await import('../dist/routes/social.js');
  const { boardBrowserDigest } = await import('../dist/services/runBoard.js');
  const { createEventInvitation } = await import('../dist/services/activityEvents.js');
  const { setGuestLink, guestCaptainState, guestTokenHash } = await import('../dist/services/weeklyRunGuests.js');
  const { localParts } = await import('../dist/services/groupActivitySeries.js');
  const app = new Hono();
  app.use('*', cors({ origin: '*' }));
  app.use('*', async (c, next) => {
    const id = c.req.header('x-fixture-user');
    if (id) c.set('auth', { internalUserId: id });
    await next();
  });
  app.route('/', runBoard);
  app.route('/', invites);
  app.route('/runs', guestPublic);
  app.route('/v1/social', social);
  const native = (id, user, suffix = '', method = 'GET', body) => app.request(`${origin}/v1/social/activity-events/${id}${suffix}`, {
    method,
    headers: { ...(user ? { 'x-fixture-user': user } : {}), 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });

  function browser() {
    const cookies = new Map();
    const request = async (path, { method = 'GET', body, headers, sendCookies = true } = {}) => {
      const response = await app.request(`${origin}${path}`, {
        method, headers: {
          'X-Forwarded-For': `fixture-${ip++}`, 'X-Plainstride-RSVP': '1',
          ...(sendCookies && cookies.size ? { Cookie: [...cookies].map(([key, value]) => `${key}=${value}`).join('; ') } : {}),
          ...(method !== 'GET' ? { Origin: origin, 'Content-Type': 'application/json' } : {}), ...headers,
        }, ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      });
      const cookie = response.headers.get('Set-Cookie');
      if (cookie) {
        const [pair] = cookie.split(';');
        const [key, value] = pair.split('=');
        cookies.set(key, value);
      }
      return response;
    };
    return {
      cookies, request,
      state: async path => (await status(request(`${path}/state`), 200)).json(),
      mutate: (path, state, action, fields, options) => {
        const operation = ['arrive', 'undoArrival'].includes(action) ? 'arrival'
          : ['finish', 'undoFinish'].includes(action) ? 'finish' : 'rsvp';
        return request(`/v1/social/activity-events/${state.eventId}/${operation}`, {
          method: action === 'withdraw' ? 'DELETE' : 'POST',
          body: { eventId: state.eventId, startsAt: state.startsAt, revision: state.revision, action, ...fields },
          ...options, headers: { 'X-Plainstride-Invitation': path.split('/').at(-1), ...options?.headers },
        });
      },
    };
  }
  const alice = browser(), bob = browser(), anon = browser();
  const mutate = async (client, path, snapshot, action, fields) => (await status(client.mutate(path, snapshot, action, fields), 200)).json();
  const signup = (...runners) => ({ share: true, runners });
  const startsAt = new Date(Date.now() - 10 * 60_000);
  const endsAt = new Date(Date.now() + 60 * 60_000);
  for (const id of ['captain', 'admin', 'member', 'outsider']) await db.user.create({ data: { id, username: id, displayName: `NATIVE-${id}`, calendarTimeZone: 'America/Chicago' } });
  const group = await db.socialGroup.create({ data: {
    name: 'Test Running Club', normalizedName: 'test running club', ownerId: 'captain', trustPolicy: 'community', visibility: 'unlisted', joinPolicy: 'open',
    city: 'Seattle', timeZone: 'America/Los_Angeles', members: { create: ['captain', 'admin', 'member'].map((userId, index) => ({ userId, displayNameSnapshot: userId, role: ['owner', 'admin', 'member'][index], status: 'active' })) },
  } });
  const makeEvent = (id, extra = {}) => db.activityEvent.create({ data: {
    id, groupId: group.id, creatorId: 'captain', title: `Synthetic run ${id}`, activityType: 'running', startsAt, endsAt,
    note: 'PRIVATE EVENT NOTE', locationName: 'Fixture meetup label', latitude: 47.2, longitude: -121.6, ...extra,
  } });
  const event = await makeEvent('occurrence', { participants: { create: { userId: 'member', status: 'going', attendanceMode: 'in_person', arrivedAt: new Date(), startedAt: startsAt, outcome: 'no_recording' } } });
  const occurrence = await createEventInvitation(event.id, 'captain');
  assert.ok(occurrence?.token, 'exercise real app link generation');
  const targeted = await createEventInvitation(event.id, 'captain', 'member');
  assert.ok(targeted?.token);
  const path = boardPath(occurrence.token);
  const appPath = new URL(occurrence.url).pathname;
  const handoff = await status(app.request(occurrence.url), 302);
  assert.equal(handoff.headers.get('location'), origin + path);
  assert.equal(handoff.headers.get('set-cookie'), null);
  assert.equal(handoff.headers.get('referrer-policy'), 'no-referrer');
  const html = await status(alice.request(path), 200);
  assert.match(html.headers.get('content-type'), /text\/html/);
  const csp = html.headers.get('content-security-policy');
  const nonce = csp.match(/script-src 'nonce-([^']+)'/)[1];
  assert.ok(csp.includes(`style-src 'nonce-${nonce}'`));
  assert.ok((await html.text()).includes(`nonce="${nonce}"`));
  assert.match(html.headers.get('set-cookie'), /^__Host-ps-rsvp-[a-f0-9]+=[A-Za-z0-9_-]{43};.*Path=\/.*HttpOnly.*Secure.*SameSite=Lax/i);
  assert.equal(html.headers.get('cache-control'), 'private, no-store');
  assert.equal(html.headers.get('referrer-policy'), 'no-referrer');
  assert.equal((await bob.request(`/runs/${occurrence.token}`)).status, 200);
  const qr = await status(anon.request(`${appPath}/review`), 302);
  assert.equal(qr.headers.get('location'), origin + path);
  assert.equal(qr.headers.get('set-cookie'), null);
  assert.match(await (await status(anon.request(`/runs/${occurrence.token}/review`), 200)).text(), /run-board-state/);

  let aliceState = await alice.state(path);
  let bobState = await bob.state(path);
  assert.equal(aliceState.eventId, event.id);
  assert.equal(aliceState.title, event.title);
  assert.equal(aliceState.timeZone, group.timeZone);
  assert.equal(aliceState.groupName, group.name);
  assert.equal(aliceState.city, group.city);
  assert.equal(aliceState.appUrl, 'https://plainstride.ai' + appPath);
  assert.equal(aliceState.boardUrl, origin + path);
  assert.equal(aliceState.emailUrl, null);
  assert.deepEqual(aliceState.counts, { going: 1, arrived: 1, finished: 0 });
  for (const key of ['roster', 'meetup', 'mine']) assert.equal(aliceState[key], null);
  assert.equal(aliceState.revision, 0);
  await status(alice.mutate(path, aliceState, 'save', signup(runner('Alice')), { sendCookies: false }), 403);
  await status(alice.mutate(path, aliceState, 'save', { share: false, runners: [runner('Alice')] }), 403);
  await status(alice.mutate(path, aliceState, 'save', signup(runner('Alice')), { headers: { Origin: 'https://fixture.invalid' } }), 403);
  await status(alice.mutate(path, aliceState, 'save', signup(runner('Alice')), { headers: { 'X-Plainstride-RSVP': '0' } }), 403);
  await status(alice.mutate(path, aliceState, 'save', signup(runner('Alice')), { headers: { 'Content-Type': 'text/plain' } }), 422);
  await status(anon.request(`${path}/state`, { headers: { Origin: 'https://fixture.invalid' } }), 403);
  for (const bad of [signup(runner('a'.repeat(25))), signup(runner('Alice', '0')), signup(runner('Alice', '12345678')), signup(runner('Alice', '', '00:00')), signup(runner('Alice', '', '12:60')), signup(runner('Alice', '', '12:15', 'ft')), signup(...Array.from({ length: 7 }, () => runner('Runner'))), { ...signup(runner('Alice')), userId: 'captain' }]) {
    await status(alice.mutate(path, aliceState, 'save', bad), 422);
  }
  assert.equal(await db.runBoardSignup.count(), 0, 'invalid reads and writes create no guest records');
  aliceState = await mutate(alice, path, aliceState, 'save', signup(runner('Alice', '5.5', '09:12'), runner('Companion')));
  const anonymous = await anon.state(path);
  assert.deepEqual(anonymous.counts, { going: 3, arrived: 1, finished: 0 });
  assert.deepEqual([anonymous.roster, anonymous.meetup, anonymous.mine], [null, null, null]);
  assert.equal(anonymous.revision, 0);
  assert.equal(aliceState.meetup, event.locationName);
  assert.equal(aliceState.canArrive, true);
  assert.equal(aliceState.canFinish, false);
  await status(alice.mutate(path, aliceState, 'finish'), 409);
  await status(bob.mutate(path, bobState, 'finish'), 409);
  bobState = await mutate(bob, path, bobState, 'save', signup(runner('Bob', '.5', '99:59', 'km')));
  assert.equal(bobState.roster.find(({ name }) => name === 'Alice').self, false);
  assert.equal(bobState.roster.find(({ name }) => name === 'Bob').self, true);
  assert.doesNotMatch(JSON.stringify(bobState), /PRIVATE|NATIVE|@|47\.2/);
  assert.equal((await db.runBoardSignup.findFirst()).browserDigest.length, 64);
  assert.ok(!JSON.stringify(await db.runBoardSignup.findMany()).includes([...alice.cookies.values()][0]));

  const aliceDigest = boardBrowserDigest(event.id, [...alice.cookies.values()][0]);
  const aliceSession = { activityEventId_browserDigest: { activityEventId: event.id, browserDigest: aliceDigest } };
  await db.runBoardSignup.update({ where: aliceSession, data: {
    claimHash: 'fixture-claim', claimExpiresAt: endsAt, claimInvitationId: occurrence.id, claimStartsAt: startsAt,
  } });
  await status(native(event.id, null, '/finish', 'POST', { finished: true }), 401);
  await status(native(event.id, 'admin', '/finish', 'POST', { finished: true }), 409);
  await status(native(event.id, 'member', '/finish', 'POST', { finished: true }), 200);
  const nativeKey = { activityEventId_userId: { activityEventId: event.id, userId: 'member' } };
  const finishedNative = await db.activityEventParticipant.findUniqueOrThrow({ where: nativeKey });
  await status(native(event.id, 'member', '/finish', 'POST', { finished: true }), 200);
  assert.deepEqual((await db.activityEventParticipant.findUniqueOrThrow({ where: nativeKey })).finishedAt, finishedNative.finishedAt);
  await status(native(event.id, 'member', '/arrival', 'POST', { arrived: false }), 409);
  const competing = await Promise.all([alice.mutate(path, aliceState, 'arrive'), alice.mutate(path, aliceState, 'arrive')]);
  assert.deepEqual(competing.map(response => response.status).sort(), [200, 409]);
  aliceState = await competing.find(response => response.ok).json();
  const cleared = await db.runBoardSignup.findUniqueOrThrow({ where: aliceSession });
  assert.deepEqual([cleared.claimHash, cleared.claimExpiresAt, cleared.claimInvitationId, cleared.claimStartsAt], [null, null, null, null]);
  assert.equal(aliceState.revision, 2);
  assert.equal(aliceState.canFinish, true);
  aliceState = await mutate(alice, path, aliceState, 'finish');
  bobState = await bob.state(path);
  assert.deepEqual(bobState.counts, { going: 4, arrived: 2, finished: 2 });
  assert.deepEqual(bobState.roster.map(({ name, status }) => [name, status]), [['Alice', 'finished'], ['Companion', 'going'], ['Bob', 'going']]);
  const captainRoster = await (await status(native(event.id, 'captain'), 200)).json();
  assert.equal(captainRoster.attendeeCount, bobState.counts.going);
  assert.equal(captainRoster.arrivedCount, bobState.counts.arrived);
  assert.equal(captainRoster.finishedCount, bobState.counts.finished);
  assert.equal(captainRoster.weeklyGuests, null);
  const webParticipants = captainRoster.participants.filter(({ person }) => person.isGuest);
  assert.deepEqual(webParticipants.map(({ person }) => person.displayName).sort(), ['Alice', 'Bob', 'Companion']);
  const aliceGuest = webParticipants.find(({ person }) => person.displayName === 'Alice');
  assert.ok(aliceGuest.arrivedAt && aliceGuest.finishedAt && !aliceGuest.startedAt && !aliceGuest.outcome && !aliceGuest.isRecording);
  assert.doesNotMatch(JSON.stringify(captainRoster), new RegExp(aliceDigest));
  const adminRoster = await (await status(native(event.id, 'admin'), 200)).json();
  assert.equal(adminRoster.participants.filter(({ person }) => person.isGuest).length, 3);
  const block = await db.socialBlock.create({ data: { blockerId: 'admin', blockedId: 'member' } });
  const limitedRoster = await (await status(native(event.id, 'admin'), 200)).json();
  assert.deepEqual([limitedRoster.attendeeCount, limitedRoster.arrivedCount, limitedRoster.finishedCount], [4, 2, 2]);
  assert.doesNotMatch(JSON.stringify(limitedRoster), /NATIVE-member/);
  assert.deepEqual([limitedRoster.latitude, limitedRoster.longitude], [event.latitude, event.longitude]);
  const socialHome = async user => (await status(app.request(origin + '/v1/social/home', {
    headers: { 'x-fixture-user': user },
  }), 200)).json();
  const homeEvent = (await socialHome('admin')).upcomingRuns.find(run => run.id === event.id);
  assert.deepEqual([homeEvent.attendeeCount, homeEvent.arrivedCount, homeEvent.finishedCount], [4, 2, 2]);
  assert.deepEqual(homeEvent.attendeePreview, []);
  await db.socialBlock.delete({ where: { id: block.id } });
  const unblocked = (await socialHome('admin')).upcomingRuns.find(run => run.id === event.id);
  assert.deepEqual(unblocked.attendeePreview.map(person => person.id), ['member']);

  // The other direction also applies when mutation responses replace a cached detail.
  const reverse = await db.socialBlock.create({ data: { blockerId: 'member', blockedId: 'captain' } });
  const limitedResults = await (await status(native(event.id, 'captain', '/results'), 200)).json();
  assert.equal(limitedResults.goingCount, 1);
  assert.deepEqual(limitedResults.participants, []);
  const futureRun = await makeEvent('blocked-roster', {
    groupId: null, // A blocked pair cannot edit a Group run. Standalone organizers can still edit.
    startsAt: new Date(Date.now() + 120 * 60_000), endsAt: new Date(Date.now() + 180 * 60_000),
    participants: { create: ['member', 'admin'].map(userId => ({ userId, status: 'going' })) },
  });
  const edited = await (await status(native(futureRun.id, 'captain', '', 'PATCH', { title: 'Updated fixture' }), 200)).json();
  const cancelledDetail = await (await status(native(futureRun.id, 'captain', '/cancel', 'POST'), 200)).json();
  const past = (await socialHome('captain')).pastEvents.find(run => run.id === futureRun.id);
  for (const response of [edited, cancelledDetail, past]) {
    assert.equal(response.attendeeCount, 2);
    assert.deepEqual(response.attendeePreview.map(person => person.id), ['admin']);
    assert.doesNotMatch(JSON.stringify(response), /NATIVE-member/);
  }
  await db.socialBlock.delete({ where: { id: reverse.id } });
  const memberRoster = await (await status(native(event.id, 'member'), 200)).json();
  assert.equal(memberRoster.attendeeCount, bobState.counts.going);
  assert.doesNotMatch(JSON.stringify(memberRoster), /Alice|Companion|Bob/);
  assert.equal(memberRoster.currentUserFinishedAt, finishedNative.finishedAt.toISOString());

  await status(native(event.id, 'member', '/finish', 'POST', { finished: false }), 200);
  await status(native(event.id, 'member', '/arrival', 'POST', { arrived: false }), 200);
  await status(native(event.id, 'member', '/rsvp', 'POST', { attendanceMode: 'virtual' }), 200);
  await status(native(event.id, 'member', '/arrival', 'POST', { arrived: true }), 409);
  await status(native(event.id, 'member', '/rsvp', 'DELETE'), 200);
  const withdrawnNative = await db.activityEventParticipant.findUniqueOrThrow({ where: nativeKey });
  assert.deepEqual([withdrawnNative.status, withdrawnNative.arrivedAt, withdrawnNative.finishedAt], ['left', null, null]);
  assert.deepEqual([withdrawnNative.startedAt, withdrawnNative.outcome], [startsAt, 'no_recording']);
  assert.equal(bobState.mine.finished, false);
  assert.equal(aliceState.canArrive, false);
  await status(alice.mutate(path, aliceState, 'undoArrival'), 409);
  aliceState = await mutate(alice, path, aliceState, 'save', signup(runner('Alice'), runner('Companion')));
  assert.ok(aliceState.mine.arrived && aliceState.mine.finished, 'edits preserve attendance');
  aliceState = await mutate(alice, path, aliceState, 'undoFinish');
  assert.ok(aliceState.mine.arrived && !aliceState.mine.finished);
  aliceState = await mutate(alice, path, aliceState, 'undoArrival');
  assert.equal(aliceState.mine.arrived, false);
  const beforeWithdraw = aliceState;
  aliceState = await mutate(alice, path, aliceState, 'withdraw');
  assert.equal(aliceState.revision, beforeWithdraw.revision + 1);
  assert.deepEqual([aliceState.mine, aliceState.meetup, aliceState.roster], [null, null, null]);
  assert.deepEqual(aliceState.counts, { going: 1, arrived: 0, finished: 0 });
  await status(alice.mutate(path, beforeWithdraw, 'save', signup(runner('Alice'))), 409);
  assert.ok(!JSON.stringify(await db.runBoardSignup.findMany()).includes('Companion'));
  const captain = await (await status(native(event.id, 'captain'), 200)).json();
  assert.deepEqual(captain.participants.filter(({ person }) => person.isGuest).map(({ person }) => person.displayName), ['Bob']);
  assert.equal(captain.weeklyGuests, null);
  assert.equal(await guestCaptainState(event.id, 'member'), null);
  assert.equal(await guestCaptainState(event.id, 'outsider'), null);
  await assert.rejects(setGuestLink(event.id, 'captain', true), { status: 404 });

  await status(anon.request(`${boardPath(targeted.token)}/state`), 404);
  const protectedHtml = await (await status(anon.request(new URL(targeted.url).pathname), 200)).text();
  assert.doesNotMatch(protectedHtml, /Test Running Club|Synthetic run occurrence|Fixture meetup label/);
  const targetedReview = await status(anon.request(new URL(targeted.url).pathname + '/review'), 200);
  assert.doesNotMatch(await targetedReview.text(), /run-board-state|Test Running Club|Synthetic run occurrence|Fixture meetup label/);
  const nonCreatorToken = 'fixture_non_captain_invitation_token';
  await db.invitation.create({ data: { kind: 'activityEvent', activityEventId: event.id, senderId: 'admin', shareToken: nonCreatorToken, tokenHash: guestTokenHash(nonCreatorToken), expiresAt: endsAt } });
  await status(anon.request(`${boardPath(nonCreatorToken)}/state`), 404);
  for (const toggled of [{ joinPolicy: 'request' }, { visibility: 'private' }, { lifecycle: 'archived' }, { scheduledActivitiesEnabled: false }, { trustPolicy: 'trusted_private' }]) {
    await db.socialGroup.update({ where: { id: group.id }, data: toggled });
    await status(bob.request(`${path}/state`), 404);
    await status(bob.mutate(path, bobState, 'arrive'), 404);
    assert.equal(await guestCaptainState(event.id, 'captain'), null);
    await db.socialGroup.update({ where: { id: group.id }, data: { joinPolicy: 'open', visibility: 'unlisted', lifecycle: 'active', scheduledActivitiesEnabled: true, trustPolicy: 'community' } });
  }
  await db.groupMember.update({ where: { groupId_userId: { groupId: group.id, userId: 'captain' } }, data: { status: 'removed' } });
  await status(bob.mutate(path, bobState, 'arrive'), 404);
  await db.groupMember.update({ where: { groupId_userId: { groupId: group.id, userId: 'captain' } }, data: { status: 'active' } });
  await db.activityEvent.update({ where: { id: event.id }, data: { startsAt: new Date(+startsAt + 60_000) } });
  await status(bob.mutate(path, bobState, 'arrive'), 409);
  await db.activityEvent.update({ where: { id: event.id }, data: { startsAt, status: 'cancelled' } });
  await status(bob.mutate(path, bobState, 'arrive'), 404);
  await db.activityEvent.update({ where: { id: event.id }, data: { status: 'scheduled', closedAt: new Date() } });
  await status(bob.request(`${path}/state`), 404);
  await db.activityEvent.update({ where: { id: event.id }, data: { closedAt: null } });
  await db.invitation.update({ where: { id: occurrence.id }, data: { expiresAt: new Date(Date.now() - 1000) } });
  await status(bob.mutate(path, bobState, 'arrive'), 404);

  const standalone = await makeEvent('standalone', { groupId: null, visibility: 'public', startsAt: new Date(Date.now() + 60 * 60_000), endsAt: new Date(Date.now() + 120 * 60_000) });
  const standaloneInvite = await createEventInvitation(standalone.id, 'captain');
  const standalonePath = boardPath(standaloneInvite.token);
  let standaloneState = await alice.state(standalonePath);
  assert.deepEqual([standaloneState.timeZone, standaloneState.groupName, standaloneState.city], ['America/Chicago', null, null]);
  standaloneState = await mutate(alice, standalonePath, standaloneState, 'save', signup(runner('Alice')));
  assert.equal(standaloneState.canArrive, false);
  await status(alice.mutate(standalonePath, standaloneState, 'arrive'), 409);
  await db.runBoardSignup.updateMany({ where: { activityEventId: standalone.id }, data: { revokedAt: new Date() } });
  standaloneState = await alice.state(standalonePath);
  assert.deepEqual([standaloneState.mine, standaloneState.meetup, standaloneState.roster], [null, null, null]);
  await status(alice.mutate(standalonePath, standaloneState, 'save', signup(runner('Cannot re-create'))), 409);
  await db.activityEvent.update({ where: { id: standalone.id }, data: { visibility: 'connections' } });
  await status(alice.request(`${standalonePath}/state`), 404);

  const local = localParts(startsAt, group.timeZone);
  const nextStarts = new Date(+startsAt + 7 * 86_400_000);
  const nextLocal = localParts(nextStarts, group.timeZone);
  const series = await db.groupActivitySeries.create({ data: {
    groupId: group.id, creatorId: 'captain', title: 'Synthetic weekly series', activityType: 'running', timeZone: group.timeZone,
    startDate: local.date, localTime: local.time, weekdays: [((new Date(`${local.date}T12:00:00Z`).getUTCDay() + 6) % 7) + 1],
  } });
  const first = await makeEvent('series-first', { seriesId: series.id, seriesFamilyId: series.familyId, occurrenceDate: local.date });
  const next = await makeEvent('series-next', { seriesId: series.id, seriesFamilyId: series.familyId, occurrenceDate: nextLocal.date, startsAt: nextStarts, endsAt: new Date(+nextStarts + 3_600_000) });
  await db.weeklyRunGuest.create({ data: { activityEventId: first.id, name: 'Verified email guest', email: 'private@example.test', participant: { create: { activityEventId: first.id, attendanceMode: 'in_person' } } } });
  const seriesLink = await setGuestLink(first.id, 'admin', true);
  const seriesAppPath = new URL(seriesLink.invitationURL).pathname;
  const token = seriesAppPath.split('/').at(-1);
  const seriesPath = boardPath(token);
  const weeklyQR = await status(anon.request(seriesAppPath + '/review'), 302);
  assert.equal(weeklyQR.headers.get('location'), origin + seriesPath);
  assert.equal(weeklyQR.headers.get('set-cookie'), null);
  assert.match(await (await status(anon.request(`/runs/${token}?email=1`), 200)).text(), /Email my confirmation/);
  await db.activityEvent.update({ where: { id: first.id }, data: { status: 'cancelled' } });
  const cancelled = await status(anon.request(seriesPath), 302);
  assert.equal(cancelled.headers.get('location'), `/runs/${token}?email=1`);
  assert.match(await (await status(anon.request(cancelled.headers.get('location')), 200)).text(), /Following run/);
  await db.activityEvent.update({ where: { id: first.id }, data: { status: 'scheduled' } });
  let seriesState = await alice.state(seriesPath);
  assert.equal(seriesState.eventId, first.id);
  assert.equal(seriesState.emailUrl, `/runs/${token}?email=1`);
  assert.equal(seriesState.mine, null);
  seriesState = await mutate(alice, seriesPath, seriesState, 'save', signup(runner('Weekly guest')));
  assert.deepEqual(seriesState.roster.map(({ name }) => name), ['Weekly guest']);
  const projection = await guestCaptainState(first.id, 'captain');
  assert.equal(projection.guestCount, 1);
  assert.deepEqual(projection.guests.map(({ name }) => name), ['Verified email guest']);
  assert.equal(seriesState.counts.going, 2);
  const weeklyDetail = await (await status(native(first.id, 'captain'), 200)).json();
  assert.equal(weeklyDetail.attendeeCount, seriesState.counts.going);
  assert.deepEqual(weeklyDetail.participants.map(({ person }) => person.displayName), ['Weekly guest']);
  assert.deepEqual(weeklyDetail.weeklyGuests.guests.map(({ name }) => name), ['Verified email guest']);
  assert.ok(!JSON.stringify(projection).includes('private@example.test'));
  await db.activityEvent.update({ where: { id: first.id }, data: { endsAt: new Date(Date.now() - 1000) } });
  assert.equal((await alice.state(seriesPath)).eventId, next.id);
  assert.equal((await alice.state(seriesPath)).revision, 0);
  await status(alice.mutate(seriesPath, seriesState, 'arrive'), 409);
  const nextState = await alice.state(seriesPath);
  await setGuestLink(next.id, 'admin', false);
  await status(alice.mutate(seriesPath, nextState, 'save', signup(runner('After revocation'))), 404);
  await status(alice.request(`${seriesPath}/state`), 404);
  assert.equal(await db.groupMember.count(), 3);
  assert.equal(await db.activityEventParticipant.count({ where: { activityEventId: event.id, status: 'going' } }), 1);
  assert.equal(await db.weeklyRunGuest.count(), 1);

  // The normal app invitation review is read-only. Only an eligible account
  // accepting the exact run can consume a personal transfer.
  const transferEvent = await makeEvent('transfer');
  const transferInvite = await createEventInvitation(transferEvent.id, 'captain');
  const transferPath = boardPath(transferInvite.token);
  const handoffBrowser = browser();
  let source = await handoffBrowser.state(transferPath);
  source = await mutate(handoffBrowser, transferPath, source, 'save', signup(runner('Transfer'), runner('Partner')));
  const issue = async (state, client = handoffBrowser, code = 200) => {
    const { eventId, startsAt, revision } = state;
    const result = await status(client.request(transferPath + '/claim', { method: 'POST', body: { eventId, startsAt, revision } }), code);
    if (code === 200) return new URL((await result.json()).url).pathname.split('/').at(-1);
  };
  const review = (token, user = 'member') => app.request(`/v1/social/invitations/token/${token}?review=true`, {
    headers: { 'x-fixture-user': user },
  });
  const accept = (token, user, snapshot = source) => app.request(`/v1/social/invitations/token/${token}/accept`, {
    method: 'POST', headers: { 'x-fixture-user': user, 'Content-Type': 'application/json' },
    body: JSON.stringify({ eventId: snapshot.eventId, startsAt: snapshot.startsAt }),
  });
  await issue(source, anon, 403);
  const invalidated = await issue(source);
  source = await mutate(handoffBrowser, transferPath, source, 'arrive');
  await status(accept(invalidated, 'member'), 404);
  source = await mutate(handoffBrowser, transferPath, source, 'finish');
  const expired = await issue(source);
  await db.runBoardSignup.update({ where: { claimHash: guestTokenHash(expired) }, data: { claimExpiresAt: new Date(0) } });
  await status(accept(expired, 'member'), 404);
  const personal = await issue(source);
  assert.ok(!JSON.stringify(await db.runBoardSignup.findMany()).includes(personal));
  const fallback = await status(app.request('/invite/activity/' + personal), 200);
  assert.match(await fallback.text(), /apple-itunes-app/);
  const reviewed = await (await status(review(personal), 200)).json();
  assert.equal(reviewed.review.eventId, transferEvent.id);
  assert.equal((await handoffBrowser.state(transferPath)).mine.finished, true);
  await status(review(personal, 'outsider'), 404);
  await status(accept(personal, 'outsider'), 404);
  await status(accept(personal, 'member', { ...source, eventId: 'changed' }), 404);
  const original = await db.activityEventParticipant.create({ data: {
    userId: 'member', activityEventId: transferEvent.id, status: 'going', startedAt: startsAt, outcome: 'no_recording',
  } });
  const attempts = await Promise.all([accept(personal, 'member'), accept(personal, 'member')]);
  assert.deepEqual(attempts.map(r => r.status).sort(), [200, 404]);
  const combined = await db.activityEventParticipant.findUniqueOrThrow({ where: { id: original.id } });
  assert.ok(combined.arrivedAt && combined.finishedAt && +combined.startedAt === +startsAt);
  assert.equal(combined.outcome, 'no_recording');
  assert.equal(await db.activityEventParticipant.count({ where: { activityEventId: transferEvent.id } }), 2);
  const linked = await handoffBrowser.state(transferPath);
  assert.equal(linked.linked, true);
  assert.equal(linked.mine, null);
  assert.equal(linked.roster, null);
  assert.equal(linked.remainingCompanions, 1);
  await status(handoffBrowser.mutate(transferPath, linked, 'undoFinish'), 409);
  const removed = await mutate(handoffBrowser, transferPath, linked, 'withdraw');
  assert.equal(removed.remainingCompanions, 0);
  assert.deepEqual(removed.counts, { going: 1, arrived: 1, finished: 1 });
  const newcomer = browser();
  source = await mutate(newcomer, transferPath, await newcomer.state(transferPath), 'save', signup(runner('Another')));
  const another = await issue(source, newcomer);
  await status(accept(another, 'admin'), 200);
  const promoted = await db.activityEventParticipant.findUniqueOrThrow({
    where: { activityEventId_userId: { activityEventId: transferEvent.id, userId: 'admin' } },
  });
  assert.equal(promoted.guestRunner, null);
  assert.equal(promoted.guestBrowserDigest, null);
  assert.equal((await newcomer.state(transferPath)).counts.going, 2);

  const throttleHeaders = { 'X-Forwarded-For': 'fixture-rate-limit' };
  for (let attempt = 0; attempt < 24; attempt++) await status(alice.mutate(seriesPath, nextState, 'save', signup(runner('Throttled')), { headers: throttleHeaders }), 404);
  const limited = await status(alice.mutate(seriesPath, nextState, 'save', signup(runner('Throttled')), { headers: throttleHeaders }), 429);
  assert.ok(limited.headers.get('retry-after'));
  assert.equal(limited.headers.get('cache-control'), 'private, no-store');
  console.log('Run board checks passed: canonical links, privacy, independent browser actions, stale and race conflicts, weekly/standalone policy, legacy email and review, and rate limiting.');
} finally {
  await db?.$disconnect();
  await postgres.stop();
  await rm(directory, { recursive: true, force: true });
}
