import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {createHash} from 'node:crypto';
import {probe, captureConfig} from './server.mjs';
const secret = 'a'.repeat(43), pullSecret = 'b'.repeat(43);
const providerDigest = createHash('sha256').update('fixture-provider').digest('hex');
const sample = {userId: 'fixture-provider', summaryId: 'summary-1', activityType: 'RUNNING', activityName: 'Fixture run', durationInSeconds: 600, startTimeInSeconds: 1700000000, distanceInMeters: 1000, samples: ['private-sample'], route: 'private-route', accessToken: 'private-token'};
async function setup(t, options = {}) {
  let now = Date.now();
  const capture = {providerDigest, pullSecret, expiresAt: now + 60000};
  const logs = [];
  const server = createServer(probe({secret, capture, now: () => now, log: event => logs.push(event), ...options}));
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => {server.closeAllConnections(); server.close();});
  const base = `http://127.0.0.1:${server.address().port}`;
  return {logs, advance: () => {now += 61000;},
    push: (activities = [sample], extra = {}) => fetch(base + '/webhooks/garmin/activities', {method: 'POST', headers: {'content-type': 'application/json', 'x-plainstride-pilot-ingress': secret}, body: JSON.stringify({activities}), ...extra}),
    pull: (value = pullSecret, suffix = '') => fetch(base + '/pilot/sample' + suffix, {method: 'POST', headers: {'x-plainstride-pilot-pull': value}})};
}
test('capture defaults off; partial, reused, malformed or overlong configuration fails closed', () => {
  const now = Date.now();
  const env = {PILOT_CAPTURE_ENABLED: 'true', PILOT_CAPTURE_PROVIDER_SHA256: providerDigest, PILOT_CAPTURE_PULL_SECRET: pullSecret, PILOT_CAPTURE_EXPIRES_AT: new Date(now + 60000).toISOString(), PILOT_INGRESS_SECRET: secret};
  assert.equal(captureConfig({}), undefined);
  assert.equal(captureConfig(env, now).providerDigest, providerDigest);
  for (const overrides of [{PILOT_CAPTURE_ENABLED: 'false'}, {PILOT_CAPTURE_PROVIDER_SHA256: 'raw-id'}, {PILOT_CAPTURE_ACTIVITY_NAME_SHA256: 'raw-name'}, {PILOT_CAPTURE_PULL_SECRET: secret}, {PILOT_CAPTURE_EXPIRES_AT: new Date(now - 1).toISOString()}, {PILOT_CAPTURE_EXPIRES_AT: new Date(now + 3600001).toISOString()}]) assert.throws(() => captureConfig({...env, ...overrides}, now));
});
test('one matched summary batch is filtered, cannot be overwritten, and pulled only once', async t => {
  const f = await setup(t);
  assert.equal((await f.pull()).status, 409);
  assert.equal((await f.push([{...sample, userId: 'other-user'}, {...sample, activityType: 'CYCLING'}])).status, 200);
  assert.equal((await f.pull()).status, 409);
  assert.equal((await f.push([sample, {...sample, userId: 'other-user'}])).status, 200);
  assert.equal((await f.push([{...sample, summaryId: 'summary-2'}])).status, 200);
  assert.equal((await f.pull('wrong')).status, 403);
  assert.equal((await f.pull(pullSecret, '?extra=1')).status, 404);
  const response = await f.pull();
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  const {samples, route, accessToken, ...expected} = sample;
  assert.deepEqual(await response.json(), {activities: [expected]});
  assert.equal((await f.pull()).status, 404);
  await f.push();
  assert.equal((await f.pull()).status, 404);
  const serialized = JSON.stringify(f.logs);
  for (const value of [sample.userId, sample.summaryId, sample.activityName, 'private-', pullSecret, secret, 'distanceInMeters']) assert.equal(serialized.includes(value), false);
});
test('untrusted push cannot capture; expiry and disabled service never release data', async t => {
  const f = await setup(t);
  assert.equal((await f.push([sample], {headers: {'content-type': 'application/json', 'x-plainstride-pilot-ingress': 'wrong'}})).status, 403);
  assert.equal((await f.pull()).status, 409);
  await f.push();
  f.advance();
  assert.equal((await f.pull()).status, 404);
  const disabled = await setup(t, {capture: undefined});
  await disabled.push();
  assert.equal((await disabled.pull()).status, 404);
});
test('nested values in selected fields are discarded rather than released', async t => {
  const f = await setup(t);
  await f.push([{...sample, deviceName: {private: 'nested-sensitive'}}]);
  const result = await (await f.pull()).json();
  assert.equal(Object.hasOwn(result.activities[0], 'deviceName'), false);
});

test('manual summaries are capture-only and normalize to a minimal activities envelope', async t => {
  const f = await setup(t);
  const manual = {...sample, Manual: true, startingLatitudeInDegree: 12, startingLongitudeInDegree: 34};
  assert.equal((await f.push([], {body: JSON.stringify({manuallyUpdatedActivities: [manual]})})).status, 200);
  const {samples, route, accessToken, ...expected} = sample;
  assert.deepEqual(await (await f.pull()).json(), {activities: [expected]});
  const disabled = await setup(t, {capture: undefined});
  assert.equal((await disabled.push([], {body: JSON.stringify({manuallyUpdatedActivities: [manual]})})).status, 400);
  assert.equal((await disabled.push()).status, 200);
  assert.equal((await disabled.pull()).status, 404);
  const serialized = JSON.stringify(f.logs);
  for (const value of ['fixture-provider', 'Fixture run', 'private-', 'startingLatitude', 'manuallyUpdatedActivities']) assert.equal(serialized.includes(value), false);
});
test('manual capture still rejects wrong identity, sport, ingress and mixed or unsupported envelopes', async t => {
  const f = await setup(t);
  const send = (items, extra = {}) => f.push([], {body: JSON.stringify({manuallyUpdatedActivities: items}), ...extra});
  assert.equal((await send([{...sample, userId: 'other'}, {...sample, activityType: 'CYCLING'}])).status, 200);
  assert.equal((await f.pull()).status, 409);
  assert.equal((await send([sample], {headers: {'content-type': 'application/json', 'x-plainstride-pilot-ingress': 'wrong'}})).status, 403);
  for (const body of [{activities: [sample], manuallyUpdatedActivities: [sample]}, {activityDetails: [sample]}, {manuallyUpdatedActivities: []}, {manuallyUpdatedActivities: [{...sample, userId: null}]}]) {
    assert.equal((await f.push([], {body: JSON.stringify(body)})).status, 400);
  }
  assert.equal((await f.pull()).status, 409);
  await send([sample]);
  f.advance();
  assert.equal((await f.pull()).status, 404);
});
test('optional exact name digest ignores missing or differing names before one-shot capture', async t => {
  const activityNameDigest = createHash('sha256').update(sample.activityName).digest('hex');
  const capture = {providerDigest, pullSecret, activityNameDigest, expiresAt: Date.now() + 60000};
  const f = await setup(t, {capture});
  const send = items => f.push([], {body: JSON.stringify({manuallyUpdatedActivities: items})});
  await send([{...sample, activityName: undefined}, {...sample, activityName: sample.activityName + ' changed'}]);
  assert.equal((await f.pull()).status, 409);
  await send([sample]);
  await send([{...sample, summaryId: 'newer'}]);
  assert.equal((await (await f.pull()).json()).activities[0].summaryId, sample.summaryId);
  assert.equal((await f.pull()).status, 404);
  assert.throws(() => probe({secret, capture: {...capture, activityNameDigest: 'invalid'}}));
});
