#!/usr/bin/env node
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { OSMNetwork } from "../dist/routePlanning/osmNetwork.js";

const [output, ...snapshots] = process.argv.slice(2);
if (!output || snapshots.length === 0) {
  throw new Error("Usage: node scripts/build-public-route-catalog.mjs new-output-dir osm-region.json ...");
}

const regions = [];
await mkdir(output);
for (const input of snapshots) {
  const source = JSON.parse(await readFile(input, "utf8"));
  const { bounds, elements, schemaVersion } = source;
  if (schemaVersion !== 1 || !Array.isArray(elements) || !Array.isArray(bounds) || bounds.length !== 4 ||
    !bounds.every(Number.isFinite) || bounds[0] < -180 || bounds[1] < -90 || bounds[2] > 180 || bounds[3] > 90 ||
    bounds[0] >= bounds[2] || bounds[1] >= bounds[3]) {
    throw new Error("Invalid normalized OSM snapshot: " + input);
  }

  const network = new OSMNetwork([source], false);
  const trails = [];
  const routeBounds = [...bounds];
  for (const trail of network.mappedTrails()) {
    const name = trail.name?.trim().slice(0, 250);
    if (!name || !trail.provenance) continue;
    trails.push({ ...trail, name, provenance: { ...trail.provenance, trailName: name } });
    const starts = trail.shape === "loop" ? trail.points : [trail.points[0], trail.points.at(-1)];
    for (const { latitude, longitude } of starts) {
      routeBounds[0] = Math.min(routeBounds[0], longitude);
      routeBounds[1] = Math.min(routeBounds[1], latitude);
      routeBounds[2] = Math.max(routeBounds[2], longitude);
      routeBounds[3] = Math.max(routeBounds[3], latitude);
    }
  }

  const file = `region-${regions.length}.json`;
  const payload = JSON.stringify(trails);
  if (Buffer.byteLength(payload) > 16 * 1024 * 1024) {
    throw new Error("Public route region exceeds 16 MiB; split the extract into smaller coverage areas: " + input);
  }
  await writeFile(join(output, file), payload);
  regions.push({ file, coverage: bounds, routeBounds });
  console.info(`${file} ${trails.length} mapped routes or sections`);
}
await writeFile(join(output, "index.json"), JSON.stringify({ version: 1, regions }));
