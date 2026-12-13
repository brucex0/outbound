import assert from "node:assert/strict";
import test from "node:test";
import type { ActivityRoutePoint } from "./activityRouteCodec.js";
import { protectSocialRoute } from "./socialRoutePrivacy.js";

const point = (latitude: number, longitude = 0, startsNewSegment = false): ActivityRoutePoint => ({
  latitude, longitude, startsNewSegment, timestamp: "2026-12-13T12:00:00.000Z",
});

test("keeps a safe middle without the start and finish zones", () => {
  const route = [0, 0.001, 0.002, 0.003, 0.004, 0.005, 0.006, 0.007, 0.008, 0.009].map((latitude) => point(latitude));
  assert.deepEqual(protectSocialRoute(route, (points) => points, 120), route.slice(2, -2));
  assert.deepEqual(protectSocialRoute(route.slice(0, 3), (points) => points, 120), []);
});

test("does not connect across a return through the start area or recording breaks", () => {
  const route = [point(0), point(0.003), point(0.005), point(0.010), point(0), point(-0.003), point(-0.004),
    point(-0.005, 0, true), point(-0.007), point(-0.007, 0.004), point(-0.007, 0.007)];
  assert.deepEqual(protectSocialRoute(route, (points) => points, 120), route.slice(1, 4));
});

test("a simplified shortcut cannot cross the endpoint zone", () => {
  const arc = [point(-0.006, 0), point(-0.006, 0.006), point(0.006, 0.006), point(0.006, 0)];
  const route = [point(0), ...arc, point(0)];
  assert.deepEqual(protectSocialRoute(route, (points) => [points[0], points.at(-1)!], 120), arc);
});
