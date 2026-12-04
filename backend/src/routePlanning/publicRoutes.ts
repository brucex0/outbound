import { readFile, stat } from "node:fs/promises";
import { join } from "node:path";
import { distance, RouteGenerationCancelled, type Coordinate, type NearbyTrail } from "./domain.js";

export type PublicRouteBounds = [west: number, south: number, east: number, north: number];
export type PublicRouteRegion = { file: string; coverage: PublicRouteBounds; routeBounds: PublicRouteBounds };
export type PublicRouteIndex = { version: 1; regions: PublicRouteRegion[] };
export type PublicRoutesResult = { trails: NearbyTrail[]; coverage: "available" | "unavailable" };

const radiusM = 25_000;
const maxRoutes = 24;
const maxResponsePoints = 120_000;
const maxFileBytes = 16 * 1024 * 1024;
const minSectionDistanceM = 500;
const maxSectionsPerTrail = 2;

function contains([west, south, east, north]: PublicRouteBounds, point: Coordinate): boolean {
  return point.latitude >= south && point.latitude <= north && point.longitude >= west && point.longitude <= east;
}

function intersectsSearch([west, south, east, north]: PublicRouteBounds, point: Coordinate): boolean {
  const latitudePadding = radiusM / 110_000;
  const outerLatitude = Math.min(89, Math.abs(point.latitude) + latitudePadding);
  const longitudePadding = latitudePadding / Math.cos(outerLatitude * Math.PI / 180);
  return point.latitude + latitudePadding >= south && point.latitude - latitudePadding <= north &&
    [point.longitude, point.longitude - 360, point.longitude + 360].some(longitude =>
      longitude + longitudePadding >= west && longitude - longitudePadding <= east);
}

function orientTrail(trail: NearbyTrail, from: Coordinate): NearbyTrail | undefined {
  if (trail.section && trail.distanceM < minSectionDistanceM) return undefined;
  const { points } = trail;
  let accessOffsetM = distance(from, points[0]);
  let startIndex = 0;
  const isLoop = trail.shape === "loop";
  if (isLoop) {
    // The final point repeats the first. Every other mapped vertex is a possible loop start.
    for (let index = 1; index < points.length - 1; index++) {
      const offset = distance(from, points[index]);
      if (offset < accessOffsetM) {
        accessOffsetM = offset;
        startIndex = index;
      }
    }
  } else {
    const farEnd = distance(from, points.at(-1)!);
    if (farEnd < accessOffsetM) {
      accessOffsetM = farEnd;
      startIndex = points.length - 1;
    }
  }
  if (accessOffsetM > radiusM) return undefined;
  const oriented = startIndex === 0 ? points : isLoop
    ? [...points.slice(startIndex, -1), ...points.slice(0, startIndex + 1)]
    : [...points].reverse();
  return { ...trail, points: oriented, start: oriented[0], accessOffsetM };
}

function rankTrails(trails: Iterable<NearbyTrail>): NearbyTrail[] {
  const sorted = [...trails].sort((first, second) =>
    Math.floor(first.accessOffsetM / 1000) - Math.floor(second.accessOffsetM / 1000) ||
    Number(Boolean(first.section)) - Number(Boolean(second.section)) ||
    first.accessOffsetM - second.accessOffsetM || first.id.localeCompare(second.id));
  const sectionCounts = new Map<string, number>();
  const results: NearbyTrail[] = [];
  for (const trail of sorted) {
    if (trail.section && trail.provenance?.trailId) {
      const parent = trail.provenance.trailId;
      const count = sectionCounts.get(parent) ?? 0;
      if (count >= maxSectionsPerTrail) continue;
      sectionCounts.set(parent, count + 1);
    }
    results.push(trail);
    if (results.length === maxRoutes) break;
  }
  return results;
}

async function loadJSON<T>(directory: string, file: string): Promise<T> {
  if (!/^[a-zA-Z0-9_-]+\.json$/.test(file)) throw new Error("Invalid public route catalog file name");
  const path = join(directory, file);
  if ((await stat(path)).size > maxFileBytes) throw new Error("Public route catalog file exceeds the size limit");
  return JSON.parse(await readFile(path, "utf8")) as T;
}

function validateBounds(value: PublicRouteBounds): boolean {
  return Array.isArray(value) && value.length === 4 && value.every(Number.isFinite) &&
    value[0] >= -180 && value[2] <= 180 && value[1] >= -90 && value[3] <= 90 &&
    value[0] <= value[2] && value[1] <= value[3];
}

class PublicRouteCatalog {
  private index?: Promise<PublicRouteIndex>;
  private regions = new Map<string, Promise<NearbyTrail[]>>();

  constructor(private readonly directory: string) {}

  private loadIndex(): Promise<PublicRouteIndex> {
    this.index ??= loadJSON<PublicRouteIndex>(this.directory, "index.json").then(index => {
      if (index.version !== 1 || !Array.isArray(index.regions) || index.regions.some(region =>
        !validateBounds(region.coverage) || !validateBounds(region.routeBounds))) {
        throw new Error("Invalid public route catalog index");
      }
      return index;
    }).catch((error: unknown) => { this.index = undefined; throw error; });
    return this.index;
  }

  private loadRegion(file: string): Promise<NearbyTrail[]> {
    const cached = this.regions.get(file);
    const routes = cached ?? loadJSON<NearbyTrail[]>(this.directory, file).catch((error: unknown) => {
      if (this.regions.get(file) === routes) this.regions.delete(file);
      throw error;
    });
    this.regions.delete(file);
    this.regions.set(file, routes);
    if (this.regions.size > 6) this.regions.delete(this.regions.keys().next().value!);
    return routes;
  }

  async nearby(from: Coordinate, signal?: AbortSignal): Promise<PublicRoutesResult> {
    if (signal?.aborted) throw new RouteGenerationCancelled();
    const { regions } = await this.loadIndex();
    let nearby: NearbyTrail[] = [];
    for (const region of regions) {
      if (signal?.aborted) throw new RouteGenerationCancelled();
      if (!intersectsSearch(region.routeBounds, from)) continue;
      const byID = new Map(nearby.map(route => [route.id, route]));
      for (const route of await this.loadRegion(region.file)) {
        const trail = orientTrail(route, from);
        if (trail && (byID.get(trail.id)?.accessOffsetM ?? Infinity) > trail.accessOffsetM) byID.set(trail.id, trail);
      }
      nearby = rankTrails(byID.values());
    }
    if (signal?.aborted) throw new RouteGenerationCancelled();
    let points = 0;
    const trails = nearby.filter(trail => {
      if (points + trail.points.length > maxResponsePoints) return false;
      points += trail.points.length;
      return true;
    });
    const coverage = trails.length || regions.some(region => contains(region.coverage, from)) ? "available" : "unavailable";
    return { trails, coverage };
  }
}

let catalog: { directory: string; source: PublicRouteCatalog } | undefined;

export async function findPublicRoutes(start: Coordinate, signal?: AbortSignal): Promise<PublicRoutesResult> {
  const directory = process.env.PUBLIC_ROUTE_CATALOG_DIR?.trim();
  if (!directory) return { trails: [], coverage: "unavailable" };
  if (catalog?.directory !== directory) catalog = { directory, source: new PublicRouteCatalog(directory) };
  return catalog.source.nearby(start, signal);
}
