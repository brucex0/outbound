import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {gateway, allowedSource, originConfig, loadSecret} from './server.mjs';
import {probe} from '../garmin-origin-pilot/server.mjs';
import {MAX_BYTES, PATH} from './http.mjs';
const secret = 'a'.repeat(43);
const origin = `https://synthetic-pilot-uc.a.run.app${PATH}`;
const sample = JSON.stringify({activities: [{userId: 'synthetic-user', summaryId: 'synthetic-summary', distanceInMeters: 123}]});
const headers = {'content-type': 'application/json', 'x-forwarded-proto': 'https', 'x-forwarded-for': '204.77.163.244, 35.201.0.1'};
async function serve(t, handler) {
  const server = createServer(handler);
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  return `http://127.0.0.1:${server.address().port}${PATH}`;
}
const request = (url, extra = {}) => fetch(url, {method: 'POST', headers, body: sample, ...extra});

test('trusted penultimate GFE source; caller prefix and internal spoof never authorize', () => {
  for (const ip of ['204.77.162.0', '204.77.163.255', '98.199.124.1', '98.199.125.255', '185.132.79.1', '208.65.207.255', '185.207.95.255', '198.233.176.1']) assert.equal(allowedSource(`${ip}, 35.201.0.1`), true);
  for (const value of [undefined, '', '204.77.163.244', '204.77.163.244, 203.0.113.7, 35.201.0.1', '204.77.163.244, 127.0.0.1, 35.201.0.1', '204.77.163.244, ::1, 35.201.0.1', '204.77.163.244, garbage', '204.77.164.1, 35.201.0.1', '098.199.124.1, 35.201.0.1']) assert.equal(allowedSource(value), false, String(value));
});
test('fixed origin rejects HTTP, credentials, alternate paths, port, query, fragment', () => {
  assert.equal(originConfig(origin).audience, 'https://synthetic-pilot-uc.a.run.app');
  for (const value of [origin.replace('https:', 'http:'), origin.replace('.run.app', '.example.com'), origin + '?x=1', origin + '#x', origin.replace('/webhooks', ':444/webhooks'), origin.replace('https://', 'https://user@'), origin + '/']) assert.throws(() => originConfig(value));
});
test('untrusted source with forged ingress/authorization denied before forwarding', async t => {
  let called = false;
  const logs = [];
  const url = await serve(t, gateway({origin, secret, fetcher: async () => { called = true; }, log: e => logs.push(e)}));
  const response = await request(url, {headers: {...headers, 'x-forwarded-for': '204.77.163.244, 203.0.113.7, 35.201.0.1', 'x-plainstride-pilot-ingress': secret, authorization: 'Bearer spoof', 'x-appengine-inbound-appid': 'spoof'}});
  assert.equal(response.status, 403);
  assert.equal(called, false);
  assert.deepEqual(logs, [{event: 'garmin_pilot_result', schema_version: 1, result: 'source_rejected', status: 403}]);
});
test('only HTTPS POST exact route and bounded uncompressed JSON accepted', async t => {
  const url = await serve(t, gateway({origin, secret, fetcher: async () => { throw new Error('must not forward'); }, log: () => {}}));
  const cases = [
    [url + '?extra=1', {}, 404], [url, {method: 'GET', body: undefined}, 405],
    [url, {headers: {...headers, 'x-forwarded-proto': 'http'}}, 403],
    [url, {headers: {...headers, 'content-type': 'text/plain'}}, 415],
    [url, {headers: {...headers, 'content-encoding': 'gzip'}}, 415],
    [url, {body: 'x'.repeat(MAX_BYTES + 1)}, 413],
  ];
  for (const [target, options, status] of cases) assert.equal((await request(target, options)).status, status);
});
test('authenticated mocked forwarding strips caller headers and only returns 200 after probe accepts', async t => {
  const logs = [];
  const probeUrl = await serve(t, probe({secret, log: e => logs.push(e)}));
  const url = await serve(t, gateway({origin, secret, identityToken: async audience => { assert.equal(audience, new URL(origin).origin); return 'synthetic-token'; }, fetcher: async (target, options) => {
    assert.equal(target, origin);
    assert.equal(options.redirect, 'error');
    assert.deepEqual(Object.keys(options.headers).sort(), ['authorization', 'content-type', 'x-plainstride-pilot-ingress']);
    assert.equal(options.headers.authorization, 'Bearer synthetic-token');
    assert.equal(options.headers['x-plainstride-pilot-ingress'], secret);
    assert.equal(options.body.toString(), sample);
    return fetch(probeUrl, options);
  }, log: e => logs.push(e)}));
  assert.equal((await request(url, {headers: {...headers, authorization: 'Bearer caller', cookie: 'private', 'x-plainstride-pilot-ingress': 'forged', 'x-cloud-trace-context': 'caller-trace'}})).status, 200);
  assert.equal(logs.length, 2);
  assert.equal(logs[0].count, 1);
  for (const excluded of ['synthetic-user', 'synthetic-summary', 'distanceInMeters', '123', secret, 'synthetic-token']) assert.equal(JSON.stringify(logs).includes(excluded), false);
});
test('origin independently rejects missing/invalid/duplicate shared headers and malformed envelope', async t => {
  const logs = [];
  const url = await serve(t, probe({secret, log: e => logs.push(e)}));
  for (const value of [undefined, 'wrong', `${secret}, ${secret}`]) {
    const auth = value ? {'x-plainstride-pilot-ingress': value} : {};
    assert.equal((await request(url, {headers: {'content-type': 'application/json', ...auth}})).status, 403);
  }
  for (const body of ['not json', '{}', '{"activities":[]}', '{"activities":[{}]}', '{"activities":[{"userId":"x","summaryId":"y"}],"activityDetails":[]}']) assert.equal((await request(url, {headers: {'content-type': 'application/json', 'x-plainstride-pilot-ingress': secret}, body})).status, 400);
});
test('origin redirects, rejection, metadata/network errors never acknowledge', async t => {
  for (const status of [202, 301, 307, 400, 403, 500]) {
    const url = await serve(t, gateway({origin, secret, identityToken: async () => 'synthetic', fetcher: async () => new Response('', {status}), log: () => {}}));
    assert.equal((await request(url)).status, 502);
  }
  const url = await serve(t, gateway({origin, secret, identityToken: async () => { throw new Error('sensitive details'); }, log: e => assert.equal(JSON.stringify(e).includes('sensitive'), false)}));
  assert.equal((await request(url)).status, 502);
});
test('Secret Manager uses scoped metadata access token and pinned version, never caller data', async () => {
  const calls = [];
  const value = await loadSecret('projects/outbound-494602/secrets/garmin-pilot-ingress-v1/versions/1', async (url, options) => {
    calls.push([url, options]);
    return new Response(JSON.stringify(calls.length === 1 ? {access_token: 'synthetic-access-token'} : {payload: {data: Buffer.from(secret).toString('base64')}}));
  });
  assert.equal(value, secret);
  assert.equal(calls[0][1].headers['Metadata-Flavor'], 'Google');
  assert.equal(calls[1][1].headers.Authorization, 'Bearer synthetic-access-token');
  assert.equal(calls[1][1].redirect, 'error');
  await assert.rejects(loadSecret('projects/p/secrets/s/versions/latest'));
});

test('production mode forwards only three source-filtered feed routes with production secret header', async t => {
  const targets = [];
  const url = await serve(t, gateway({origin, secret, production: true, identityToken: async () => 'synthetic', fetcher: async (target, options) => {
    targets.push(target);
    assert.equal(options.headers['x-plainstride-garmin-ingress'], secret);
    assert.equal(options.headers['x-plainstride-pilot-ingress'], undefined);
    assert.equal(options.headers.authorization, 'Bearer synthetic');
    assert.equal(Object.keys(options.headers).length, 3);
    return new Response(null, {status: 200});
  }, log: () => {}}));
  for (const path of ['activities', 'deregistrations', 'user-permissions']) {
    assert.equal((await request(url.replace(/activities$/, path))).status, 200);
    assert.equal(targets.at(-1), origin.replace(/activities$/, path));
  }
  for (const suffix of ['process', 'activities?x=1', 'activities/', 'oauth/start']) assert.equal((await request(url.replace(/activities$/, suffix))).status, 404);
  assert.equal(targets.length, 3);
  assert.equal((await request(url, {headers: {...headers, 'x-forwarded-for': '204.77.163.244, 203.0.113.7, 35.201.0.1'}})).status, 403);
  assert.equal(targets.length, 3);
});
