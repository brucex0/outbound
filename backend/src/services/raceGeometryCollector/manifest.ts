import { z } from "zod";
import { courseYearId, manifestSchema, pointSchema } from "../raceCatalog/domain.js";
import { northAmericanRegions } from "../raceCollector.js";

export const MAX_COURSES = 10_000;
export const MAX_MANIFEST_BYTES = 16_000_000;
export const countries = ["US", "CA"] as const;
export const distances = manifestSchema.shape.distanceCategory.options;
const regions = new Set(northAmericanRegions.map(({ country, state }) => `${country}-${state}`));

const httpsUrl = z.string().max(2048).url().refine(value => {
  try {
    const url = new URL(value);
    return url.protocol === "https:" && !url.username && !url.password;
  } catch {
    return false;
  }
});
const coordinate = pointSchema.omit({ altitude: true });
const directionEvidence = z.object({
  note: z.string().trim().min(1).max(2000),
  start: coordinate.optional(),
  finish: coordinate.optional(),
}).strict().refine(value => !!value.start === !!value.finish);
const course = z.object({
  courseId: manifestSchema.shape.courseId,
  name: manifestSchema.shape.name,
  country: z.enum(countries),
  region: z.string().regex(/^[A-Z]{2}$/),
  year: z.number().int().min(1896).max(2200),
  distance: manifestSchema.shape.distanceCategory,
  evidenceUrl: httpsUrl,
  evidenceNote: z.string().trim().min(1).max(2000).optional(),
  mapUrl: httpsUrl.optional(),
  localPath: z.string().min(1).max(4096).optional(),
  geometryUrl: httpsUrl.optional(),
  format: manifestSchema.shape.format,
  yearEvidenceVerified: z.boolean().optional(),
  directionEvidence: directionEvidence.optional(),
}).strict()
  .refine(value => regions.has(`${value.country}-${value.region}`), { path: ["region"] })
  .refine(value => !(value.localPath && value.geometryUrl) && Boolean(value.format) === Boolean(value.localPath || value.geometryUrl), { path: ["format"] });
const inventory = z.object({ version: z.literal(1), courses: z.array(course).max(MAX_COURSES) }).strict();

export type Course = z.infer<typeof course>;
export type Country = Course["country"];
export type RaceDistance = Course["distance"];

export function parseCollectionManifest(input: unknown) {
  const result = inventory.safeParse(input);
  if (!result.success) {
    // Paths contain schema field names and row indices only.
    const path = result.error.issues[0]?.path.join(".");
    throw new Error(path ? `manifest_invalid_${path}` : "manifest_invalid");
  }
  const editions = new Set<string>();
  const identities = new Map<string, Course>();
  for (const row of result.data.courses) {
    const edition = courseYearId(row.courseId, row.year);
    if (editions.has(edition)) throw new Error("manifest_duplicate_course_year");
    editions.add(edition);
    const existing = identities.get(row.courseId);
    if (existing && (existing.country !== row.country || existing.distance !== row.distance)) {
      throw new Error("manifest_inconsistent_course_identity");
    }
    identities.set(row.courseId, row);
  }
  return result.data.courses;
}
