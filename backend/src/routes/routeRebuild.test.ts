import assert from "node:assert/strict";
import test, { type TestContext } from "node:test";
import { Hono } from "hono";
import { getPrismaClient } from "../services/prisma.js";
import type { AppEnv, AuthContext } from "../types/hono.js";
import routes from "./routePlanning.js";

const start = { latitude: 47.6, longitude: -122.3 };
const middle = { latitude: 47.61, longitude: -122.32 };
const end = { latitude: 47.63, longitude: -122.35 };
const request = { stops: [start, end], mode: "walking" };
const path = "/v1/routes/rebuild";

function geometry(coordinates: number[][]) {
  return Response.json({
    metadata: { attribution: "Fixture routing provider" },
    features: [{ geometry: { type: "LineString", coordinates } }],
  });
}

function fixture(t: TestContext) {
  const key = process.env.ORS_API_KEY;
  const base = process.env.ORS_API_BASE_URL;
  process.env.ORS_API_KEY = "fixture-key";
  process.env.ORS_API_BASE_URL = "https://ors.example.test";
  t.after(() => {
    if (key === undefined) delete process.env.ORS_API_KEY;
    else process.env.ORS_API_KEY = key;
    if (base === undefined) delete process.env.ORS_API_BASE_URL;
    else process.env.ORS_API_BASE_URL = base;
  });

  const users = getPrismaClient().user;
  const findUser = users.findUnique;
  users.findUnique = (async ({ where }: { where: { id: string } }) => ({
    id: where.id.replace("account-alias", "account"),
  })) as unknown as typeof findUser;
  t.after(() => { users.findUnique = findUser; });
  const events = t.mock.method(console, "info", () => {});
  const failures = t.mock.method(console, "error", () => {});
  const calls: { url: string; init?: RequestInit }[] = [];
  let provider = () => geometry([[-122.3, 47.6, 4], [-122.35, 47.63]]);
  t.mock.method(globalThis, "fetch", async (url: string, init?: RequestInit) => {
    calls.push({ url, init });
    return provider();
  });

  const app = new Hono<AppEnv>();
  app.use("*", async (c, next) => {
    const account = c.req.header("X-Test-Account");
    c.set("auth", account ? { internalUserId: account } as AuthContext : null);
    await next();
  });
  app.route("/v1/routes", routes);

  let account = 0;
  function post(payload: unknown = request, id: string | null = `route-rebuild-${t.name}-${++account}`, signal?: AbortSignal) {
    const headers = new Headers({ "Content-Type": "application/json" });
    if (id) headers.set("X-Test-Account", id);
    return app.request(path, {
      method: "POST",
      headers,
      body: typeof payload === "string" ? payload : JSON.stringify(payload),
      signal,
    });
  }
  return { post, calls, events, failures, respondWith: (next: typeof provider) => { provider = next; } };
}

test("rebuild sends ordered distinct walking and cycling stops and returns provider geometry", async t => {
  const { post, calls, respondWith } = fixture(t);
  const connector = { latitude: 47.61, longitude: -122.3 };
  respondWith(() => geometry([
    [-122.3, 47.6, 4], [-122.3, 47.61], [-122.32, 47.61], [-122.35, 47.63], [-122.3, 47.6],
  ]));
  const walking = await post({ stops: [start, start, middle, end, start], mode: "walking" });
  assert.equal(walking.status, 200);
  assert.equal(walking.headers.get("Cache-Control"), "private, no-store");
  const route = await walking.json() as { points: unknown; distanceM: number; attribution: string };
  assert.deepEqual(route.points, [{ ...start, altitude: 4 }, connector, middle, end, start]);
  assert.ok(route.distanceM > 10_000 && route.distanceM < 11_500);
  assert.equal(route.attribution, "Fixture routing provider");
  respondWith(() => geometry([[-122.3, 47.6], [-122.35, 47.63]]));
  const cycling = await post({ stops: [start, end], mode: "cycling" });
  assert.equal(cycling.status, 200);
  assert.deepEqual((await cycling.json() as { points: unknown }).points, [start, end]);
  assert.equal(calls.length, 2);
  assert.equal(calls[0].url, "https://ors.example.test/v2/directions/foot-walking/geojson");
  assert.deepEqual(JSON.parse(String(calls[0].init?.body)), {
    coordinates: [[-122.3, 47.6], [-122.32, 47.61], [-122.35, 47.63], [-122.3, 47.6]],
    elevation: true,
    instructions: false,
  });
  assert.equal(calls[0].init?.redirect, "manual");
  assert.equal(calls[1].url, "https://ors.example.test/v2/directions/cycling-regular/geojson");
});

test("rebuild authenticates, validates, caps the body, and rate limits by account", async t => {
  const { post, calls } = fixture(t);
  const unauthorized = await post(request, null);
  assert.equal(unauthorized.status, 401);
  assert.equal(unauthorized.headers.get("Cache-Control"), "private, no-store");
  for (const invalid of [
    { ...request, stops: [start] },
    { ...request, stops: Array.from({ length: 13 }, (_, i) => i % 2 ? start : end) },
    { ...request, stops: [start, start] },
    { ...request, stops: [start, { ...end, latitude: 90.1 }] },
    { ...request, stops: [start, { ...end, longitude: -180.1 }] },
    { ...request, stops: [start, { ...end, latitude: "47.63" }] },
    { ...request, stops: [start, { ...end, latitude: Infinity }] },
    { ...request, mode: "driving" },
    "{",
  ]) {
    const result = await post(invalid);
    assert.equal(result.status, 400);
    assert.equal((await result.json() as { code: string }).code, "route_rebuild_invalid");
  }
  assert.equal((await post(" ".repeat(2049))).status, 413);
  assert.equal(calls.length, 0);

  for (let attempt = 0; attempt < 6; attempt++) {
    assert.equal((await post(request, "limited-account")).status, 200);
  }
  const throttled = await post(request, "limited-account-alias");
  assert.equal(throttled.status, 429);
  assert.ok(throttled.headers.get("Retry-After"));
  assert.equal(calls.length, 6);
  assert.equal((await post(request, "another-account")).status, 200);
});

test("rebuild distinguishes unroutable directions, upstream failures, and cancellation", async t => {
  const { post, calls, events, failures, respondWith } = fixture(t);
  for (const code of [2004, 2009, 2010]) {
    respondWith(() => Response.json({ error: { code } }, { status: 404 }));
    const result = await post();
    assert.equal(result.status, 422);
    assert.equal((await result.json() as { code: string }).code, "route_rebuild_unroutable");
  }
  respondWith(() => geometry([[-122.3, 47.6], [-122.3, 47.6]]));
  assert.equal((await post()).status, 422);
  respondWith(() => geometry(Array.from({ length: 50_001 }, () => [-122.3, 47.6])));
  assert.equal((await post()).status, 422);

  respondWith(() => Response.json({ error: "private provider diagnostic" }, { status: 404 }));
  const failure = await post();
  assert.equal(failure.status, 503);
  assert.equal(failure.headers.get("Cache-Control"), "private, no-store");
  assert.equal((await failure.json() as { code: string }).code, "route_rebuild_unavailable");
  assert.deepEqual(failures.mock.calls.at(-1)?.arguments, [
    "route_rebuild failed", { category: "configuration", providerStatus: 404 },
  ]);
  respondWith(() => geometry([[-122.3, 47.6], [-122.35, 987.63]]));
  assert.equal((await post()).status, 503);
  respondWith(() => { throw new DOMException("private upstream timeout", "TimeoutError"); });
  assert.equal((await post()).status, 503);
  assert.deepEqual(failures.mock.calls.at(-1)?.arguments, [
    "route_rebuild failed", { category: "timeout", providerStatus: undefined },
  ]);

  const controller = new AbortController();
  respondWith(() => {
    controller.abort();
    throw controller.signal.reason;
  });
  const cancel = await post(request, undefined, controller.signal);
  assert.equal(cancel.status, 499);
  assert.equal(calls.at(-1)?.init?.signal?.aborted, true);
  assert.equal(failures.mock.callCount(), 3);
  assert.ok(events.mock.calls.every(call =>
    /^\{"event":"route_rebuild_result","schema_version":1,"result":"[a-z_]+"\}$/.test(String(call.arguments[0]))
  ));
});
