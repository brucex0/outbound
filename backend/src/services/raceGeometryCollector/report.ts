import type { CollectionEntry } from "./collection.js";
import { countries, distances } from "./manifest.js";

function summarize(entries: CollectionEntry[]) {
  const uniqueGeometries = new Set<string>();
  const coursesWithGeometry = new Set<string>();
  const counts = { editionRows: entries.length, collected: 0, mapOnly: 0, evidenceOnly: 0, failed: 0, deferred: 0,
    failedWithMap: 0, deferredWithMap: 0, operatorVerifiedYearsWithGeometry: 0, forwardAnchorMatches: 0 };
  const failures = new Map<string, { category: string; httpStatus?: number; count: number }>();
  for (const entry of entries) {
    switch (entry.status) {
      case "collected":
        counts.collected++;
        uniqueGeometries.add(entry.inspection.geometryHash);
        coursesWithGeometry.add(entry.course.courseId);
        if (entry.course.yearEvidenceVerified) counts.operatorVerifiedYearsWithGeometry++;
        if (entry.inspection.direction.status === "anchors_match") counts.forwardAnchorMatches++;
        break;
      case "map_only": counts.mapOnly++; break;
      case "evidence_only": counts.evidenceOnly++; break;
      case "deferred":
        counts.deferred++;
        if (entry.course.mapUrl) counts.deferredWithMap++;
        break;
      case "failed": {
        counts.failed++;
        if (entry.course.mapUrl) counts.failedWithMap++;
        const key = [entry.failure.category, entry.failure.httpStatus ?? ""].join(":");
        const previous = failures.get(key);
        if (previous) previous.count++;
        else failures.set(key, { ...entry.failure, count: 1 });
        break;
      }
    }
  }
  return { ...counts, uniqueGeometries: uniqueGeometries.size, coursesWithGeometry: coursesWithGeometry.size,
    duplicateGeometryRows: counts.collected - uniqueGeometries.size, failures: [...failures.values()] };
}

const TARGET_GEOMETRIES = 10_000;

export function buildCoverageReport(collection: { entries: CollectionEntry[]; attempted: number; resumed: number }) {
  const { entries, attempted, resumed } = collection;
  const totals = summarize(entries);
  const byCountryAndDistance = countries.flatMap(country => distances.map(distance => ({
    country, distance, ...summarize(entries.filter(entry => entry.course.country === country && entry.course.distance === distance)),
  })));
  const regions = new Map<string, CollectionEntry[]>();
  for (const entry of entries) {
    const key = `${entry.course.country}-${entry.course.region}`;
    const group = regions.get(key);
    if (group) group.push(entry);
    else regions.set(key, [entry]);
  }
  const byRegion = [...regions.keys()].sort().map(region => ({ region, ...summarize(regions.get(region)!) }));
  const fullMarathonUniqueGeometries = summarize(entries.filter(entry => entry.course.distance === "marathon")).uniqueGeometries;
  return {
    version: 1,
    generatedAt: new Date().toISOString(),
    attempted,
    resumed,
    redistributionRights: "pending",
    totals,
    byCountryAndDistance,
    byRegion,
    target: {
      uniqueGeometries: TARGET_GEOMETRIES,
      remaining: Math.max(0, TARGET_GEOMETRIES - totals.uniqueGeometries),
      fullMarathonUniqueGeometries,
      remainingFullMarathon: Math.max(0, TARGET_GEOMETRIES - fullMarathonUniqueGeometries),
    },
    entries,
  };
}
