import type { ActivityRoutePoint } from "./activityRouteCodec.js";

// Completed Social posts only. Unknown/wider audiences retain protection.
// Read at the policy boundary so deployment configuration is the single switch.
export function socialRoutePrivacyPolicy(post: { visibility: string; hideRouteEndpoints: boolean }) {
  const paused = post.visibility === "connections"
    && process.env.SOCIAL_CONNECTIONS_ROUTE_MASKING_ENABLED !== "true";
  return {
    canEditMapVisibility: !paused,
    hideRouteEndpoints: !paused && post.hideRouteEndpoints,
  };
}

type Coordinate = Pick<ActivityRoutePoint, "latitude" | "longitude">;

// Leave room for coordinate rounding when serializing the public polyline.
const protectedEndpointRadiusMeters = 202;

function distanceMeters(a: Coordinate, b: Coordinate): number {
  const radians = Math.PI / 180;
  const halfLatitude = (b.latitude - a.latitude) * radians / 2;
  const halfLongitude = (b.longitude - a.longitude) * radians / 2;
  const haversine = Math.sin(halfLatitude) ** 2
    + Math.cos(a.latitude * radians) * Math.cos(b.latitude * radians) * Math.sin(halfLongitude) ** 2;
  return 12_742_000 * Math.asin(Math.sqrt(Math.min(1, haversine)));
}

function clearsEndpoint(center: Coordinate, a: Coordinate, b: Coordinate, length: number): boolean {
  // For a point on the edge, the triangle inequality bounds its distance to
  // the center by half the sum of the endpoint distances minus the edge length.
  return distanceMeters(center, a) + distanceMeters(center, b) - length >= 2 * protectedEndpointRadiusMeters;
}

// A feed preview supports one polyline. Keep the longest connected visible
// portion so revisits near either endpoint do not introduce a connecting line.
export function protectSocialRoute(
  points: ActivityRoutePoint[],
  simplify: (visible: ActivityRoutePoint[]) => Coordinate[],
  maxPoints: number,
): Coordinate[] {
  const start = points[0];
  const end = points.at(-1);
  if (!start || !end || points.length < 2) return [];

  const edgeIsVisible = (a: Coordinate, b: Coordinate, length: number) =>
    clearsEndpoint(start, a, b, length) && clearsEndpoint(end, a, b, length);

  let bestStart = 0;
  let bestEnd = 0;
  let bestLength = 0;
  let runStart = 0;
  let runLength = 0;
  for (let i = 1; i < points.length; i++) {
    const a = points[i - 1];
    const b = points[i];
    const length = distanceMeters(a, b);
    if (b.startsNewSegment || !edgeIsVisible(a, b, length)) {
      runStart = i;
      runLength = 0;
      continue;
    }
    runLength += length;
    if (runLength > bestLength) {
      bestStart = runStart;
      bestEnd = i;
      bestLength = runLength;
    }
  }
  if (bestLength === 0) return [];

  const visible = points.slice(bestStart, bestEnd + 1);
  const preview = simplify(visible);
  if (preview.every((b, index) => index === 0 || edgeIsVisible(preview[index - 1], b, distanceMeters(preview[index - 1], b)))) {
    return preview;
  }
  // A simplification shortcut can cross a protected area. Keep adjacent
  // recorded points when the shortcut cannot be proved safe.
  return visible.slice(0, maxPoints);
}
