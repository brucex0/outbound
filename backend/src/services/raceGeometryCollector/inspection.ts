import { distance } from "../../routePlanning/domain.js";
import { sha256, type Point } from "../raceCatalog/domain.js";
import type { Course } from "./manifest.js";

const NOMINAL_METERS = { marathon: 42_195, half_marathon: 21_097.5 };
const DISTANCE_TOLERANCE = 0.1;
const ANCHOR_TOLERANCE_M = 150;

function orderedShapeHash(points: Point[]) {
  const coordinates: [number, number][] = [];
  for (const point of points) {
    const lat = Math.round(point.latitude * 1_000_000);
    const lon = Math.round(point.longitude * 1_000_000);
    const previous = coordinates.at(-1);
    if (previous?.[0] !== lon || previous[1] !== lat) coordinates.push([lon, lat]);
  }
  return sha256(JSON.stringify(coordinates));
}

function inspectDirection(start: Point, finish: Point, evidence: Course["directionEvidence"]) {
  if (!evidence?.start || !evidence.finish) {
    return { status: evidence ? "operator_note" : "unverified" };
  }
  const offsetsM = {
    startToStart: Math.round(distance(start, evidence.start)),
    finishToFinish: Math.round(distance(finish, evidence.finish)),
    startToFinish: Math.round(distance(start, evidence.finish)),
    finishToStart: Math.round(distance(finish, evidence.start)),
  };
  const forward = Math.max(offsetsM.startToStart, offsetsM.finishToFinish) <= ANCHOR_TOLERANCE_M;
  const reverse = Math.max(offsetsM.startToFinish, offsetsM.finishToStart) <= ANCHOR_TOLERANCE_M;
  if (forward && reverse) return { status: "anchors_ambiguous", offsetsM };
  if (forward) return { status: "anchors_match", offsetsM };
  if (reverse) return { status: "anchors_reversed", offsetsM };
  return { status: "anchors_mismatch", offsetsM };
}

export function inspectGeometry(points: Point[], course: Course) {
  const start = points[0]!;
  const finish = points.at(-1)!;
  let lengthM = 0;
  let maxSegmentM = 0;
  for (let i = 1; i < points.length; i++) {
    const segmentM = distance(points[i - 1], points[i]);
    lengthM += segmentM;
    maxSegmentM = Math.max(maxSegmentM, segmentM);
  }
  const nominalDistanceM = NOMINAL_METERS[course.distance];
  const distancePlausible = Math.abs(lengthM - nominalDistanceM) <= nominalDistanceM * DISTANCE_TOLERANCE;
  return {
    geometryHash: orderedShapeHash(points),
    pointCount: points.length,
    lengthM: Math.round(lengthM),
    nominalDistanceM,
    distancePlausible,
    maxSegmentM: Math.round(maxSegmentM),
    start,
    finish,
    endpointSeparationM: Math.round(distance(start, finish)),
    direction: inspectDirection(start, finish, course.directionEvidence),
  };
}

export type GeometryInspection = ReturnType<typeof inspectGeometry>;
