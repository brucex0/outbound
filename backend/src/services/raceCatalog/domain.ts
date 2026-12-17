import { createHash } from "node:crypto";
import { z } from "zod";
import { XMLParser, XMLValidator } from "fast-xml-parser";

const url = z.string().url().refine(value => new URL(value).protocol === "https:", "HTTPS required");
export const pointSchema = z.object({ latitude: z.number().finite().min(-90).max(90), longitude: z.number().finite().min(-180).max(180), altitude: z.number().finite().optional() }).strict();
export const manifestSchema = z.object({
  courseId: z.string().regex(/^[a-z0-9][a-z0-9_-]{2,119}$/), name: z.string().trim().min(1).max(200),
  distanceCategory: z.enum(["marathon", "half_marathon"]),
  city: z.string().trim().min(1).max(120), aliases: z.array(z.string().trim().min(1).max(120)).max(50).default([]),
  sourceUrl: url, attribution: z.string().max(1000).optional(),
  provenance: z.object({ url, observedAt: z.string().datetime(), note: z.string().min(1).max(2000) }).strict(),
  rights: z.object({ status: z.enum(["pending", "permitted"]), url: url.optional(), note: z.string().min(1).max(2000) }).strict(),
  access: z.enum(["verified_public", "race_day_only", "unknown"]),
  direction: z.enum(["source_race_order", "unverified"]),
  geometryVerified: z.boolean(), distanceM: z.number().positive().max(100000).nullable().default(null),
  start: pointSchema.nullable().default(null), format: z.enum(["gpx", "kml", "geojson"]).optional(),
  synthetic: z.boolean().default(false),
}).strict();
export type Manifest = z.infer<typeof manifestSchema>;
export type Point = z.infer<typeof pointSchema>;
export type CatalogDocument = Manifest & { points?: Point[]; artifactHash?: string };
export function sha256(bytes: string | Buffer) { return createHash("sha256").update(bytes).digest("hex"); }
export function normalizeSearch(value: string) { return value.normalize("NFKD").replace(/\p{M}/gu, "").toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim(); }
export function searchTerms(value: string) {
  return normalizeSearch(value.replace(/half[ -]?marathon|21\.1\s*k(?:m)?|13\.1\s*miles?/gi, " half marathon ").replace(/42\.2\s*k(?:m)?|26\.2\s*miles?/gi, " marathon ")).split(/\s+/).filter(Boolean);
}
export function raceSearch(value: string) {
  const terms = searchTerms(value);
  const halfIndex = terms.findIndex((term, index) => term === "half" && terms[index + 1] === "marathon");
  if (halfIndex >= 0) return { category: "half_marathon" as const, terms: terms.filter((_, index) => index !== halfIndex && index !== halfIndex + 1) };
  const marathonIndex = terms.indexOf("marathon");
  if (marathonIndex >= 0) return { category: "marathon" as const, terms: terms.filter((_, index) => index !== marathonIndex) };
  return { category: null, terms };
}
export function parseArtifact(format: Manifest["format"], bytes: Buffer): Point[] {
  if (bytes.length > 8_000_000) throw new Error("artifact_too_large");
  const numeric = (value: unknown) => { if ((typeof value !== "string" && typeof value !== "number") || String(value).trim() === "" || !Number.isFinite(Number(value))) throw new Error("invalid_coordinate"); return Number(value); };
  let raw: unknown[];
  if (format === "geojson") {
    const json = JSON.parse(bytes.toString()); const geometry = json.type === "Feature" ? json.geometry : json;
    if (geometry.type !== "LineString") throw new Error("single_linestring_required");
    raw = z.array(z.array(z.number().finite()).min(2).max(3)).parse(geometry.coordinates).map(p => ({ longitude: p[0], latitude: p[1], ...(p[2] == null ? {} : { altitude: p[2] }) }));
  } else {
    const xml = bytes.toString();
    if (/<!DOCTYPE|<!ENTITY/i.test(xml) || XMLValidator.validate(xml) !== true) throw new Error("invalid_xml");
    const parsed = new XMLParser({ ignoreAttributes: false, attributeNamePrefix: "", removeNSPrefix: true }).parse(xml);
    const array = (value: any) => value == null ? [] : Array.isArray(value) ? value : [value];
    if (format === "gpx") {
      const tracks = array(parsed.gpx?.trk), routes = array(parsed.gpx?.rte);
      if (tracks.length === 1 && !routes.length && array(tracks[0].trkseg).length === 1) raw = array(array(tracks[0].trkseg)[0].trkpt);
      else if (!tracks.length && routes.length === 1) raw = array(routes[0].rtept);
      else throw new Error("single_continuous_track_required");
      raw = raw.map((p: any) => ({ latitude: numeric(p.lat), longitude: numeric(p.lon), ...(p.ele == null ? {} : { altitude: numeric(p.ele) }) }));
    } else if (format === "kml") {
      const lines: any[] = [];
      const visit = (value: any) => { if (!value || typeof value !== "object") return; for (const [key, child] of Object.entries(value)) { if (key === "LineString") lines.push(...array(child)); else if (Array.isArray(child)) child.forEach(visit); else visit(child); } };
      visit(parsed);
      if (lines.length !== 1 || typeof lines[0].coordinates !== "string") throw new Error("single_linestring_required");
      raw = lines[0].coordinates.trim().split(/\s+/).map((v: string) => { const p = v.split(",").map(numeric); if (p.length < 2 || p.length > 3) throw new Error("invalid_coordinate"); return { longitude: p[0], latitude: p[1], ...(p.length < 3 ? {} : { altitude: p[2] }) }; });
    } else throw new Error("format_required");
  }
  const points = z.array(pointSchema).min(2).max(100000).parse(raw);
  if (points.every(p => p.latitude === points[0].latitude && p.longitude === points[0].longitude)) throw new Error("degenerate_geometry");
  return points;
}
export function prepareDocument(input: unknown, artifact?: Buffer): CatalogDocument {
  const manifest = manifestSchema.parse(input);
  if (new Date(manifest.provenance.observedAt).getTime() > Date.now()) throw new Error("future_evidence");
  if (artifact && !manifest.format) throw new Error("format_required");
  if (!artifact && manifest.format) throw new Error("artifact_required");
  const points = artifact ? parseArtifact(manifest.format, artifact) : undefined;
  return { ...manifest, ...(points ? { points, start: points[0], artifactHash: sha256(artifact!) } : {}) };
}
export function assertPublishable(doc: Pick<Manifest, "synthetic" | "rights" | "geometryVerified" | "direction"> & { points?: Point[]; geometry?: unknown }) {
  if (doc.synthetic) throw new Error("synthetic_publication_forbidden");
  if ((doc.points || doc.geometry) && (doc.rights.status !== "permitted" || !doc.rights.url || !doc.geometryVerified || doc.direction !== "source_race_order")) throw new Error("geometry_review_and_rights_required");
}
export function canonicalJSON(value: unknown): string {
  if (Array.isArray(value)) return "[" + value.map(canonicalJSON).join(",") + "]";
  if (value && typeof value === "object") return "{" + Object.entries(value).filter(([, v]) => v !== undefined).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)).map(([k, v]) => JSON.stringify(k) + ":" + canonicalJSON(v)).join(",") + "}";
  return JSON.stringify(value);
}
export function revisionId(doc: CatalogDocument) { return `race_rev_${sha256(canonicalJSON(doc))}`; }

export const yearAssociationSchema = z.object({
  courseId: manifestSchema.shape.courseId, revisionId: z.string().regex(/^race_rev_[a-f0-9]{64}$/),
  year: z.number().int().min(1896).max(2200),
  evidence: z.object({ url, observedAt: z.string().datetime(), editionYear: z.number().int(), verified: z.boolean(), note: z.string().min(1).max(2000) }).strict(),
}).strict();
export type YearAssociationInput = z.infer<typeof yearAssociationSchema>;
export function prepareYearAssociation(input: unknown) {
  const value = yearAssociationSchema.parse(input);
  if (value.year !== value.evidence.editionYear) throw new Error("edition_mismatch");
  if (Date.parse(value.evidence.observedAt) > Date.now()) throw new Error("future_evidence");
  return value;
}
export function courseYearId(courseId: string, year: number) { return `race_year_${sha256(canonicalJSON([courseId, year]))}`; }
export function associationId(value: YearAssociationInput) { return `race_assoc_${sha256(canonicalJSON(value))}`; }
