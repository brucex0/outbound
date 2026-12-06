import { z } from "zod";

const indoorFlagSchema = z.object({ indoor: z.union([
  z.boolean(), z.object({ isIndoor: z.boolean().optional(), indoor: z.boolean().optional() }),
]) });
const locationSchema = z.object({ indoor: z.object({ workoutLocation: z.object({
  latitude: z.number().finite().min(-90).max(90), longitude: z.number().finite().min(-180).max(180),
}) }) });

export function isIndoorActivity(clientData: unknown): boolean {
  const parsed = indoorFlagSchema.safeParse(clientData);
  if (!parsed.success) return false;
  const indoor = parsed.data.indoor;
  return typeof indoor === "boolean" ? indoor : (indoor.isIndoor ?? indoor.indoor) === true;
}

/** Snapshot once at post creation. Never call from reads, edits, or legacy backfill.
 * Fixed global cells cover >=2 km north/south and east/west (except the pole itself).
 * Longitude cell widths use the band's most polar edge; polar bands cover all longitudes.
 * Output intentionally contains no measured location, accuracy or capture time.
 */
export function newSocialIndoorArea(clientData: unknown) {
  const parsed = locationSchema.safeParse(clientData);
  if (!parsed.success || !isIndoorActivity(clientData)) return undefined;
  const location = parsed.data.indoor.workoutLocation;
  if (!location) return undefined;
  const latitudeStep = 180 / 9000; // ~2.22 km, fixed origin and spacing.
  const band = Math.min(8999, Math.floor((location.latitude + 90) / latitudeStep));
  const south = -90 + band * latitudeStep;
  const north = band === 8999 ? 90 : south + latitudeStep;
  const polarEdge = Math.max(Math.abs(south), Math.abs(north));
  const columns = polarEdge >= 89.98 ? 1 : Math.max(1, Math.floor(360 * 111_000 * Math.cos(polarEdge * Math.PI / 180) / 2200));
  const longitudeStep = 360 / columns;
  const column = Math.min(columns - 1, Math.floor((location.longitude + 180) / longitudeStep));
  return { south, north, west: column === 0 ? -180 : -180 + column * longitudeStep,
    east: column === columns - 1 ? 180 : -180 + (column + 1) * longitudeStep };
}

const areaSchema = z.object({
  south: z.number().finite().min(-90).max(90), north: z.number().finite().min(-90).max(90),
  west: z.number().finite().min(-180).max(180), east: z.number().finite().min(-180).max(180),
}).refine((area) => area.south < area.north && area.west < area.east);

/** Reads use only the immutable post snapshot, never the private location. */
export function socialIndoorPresentation(clientData: unknown, storedArea: unknown) {
  const isIndoor = isIndoorActivity(clientData);
  const area = areaSchema.safeParse(storedArea);
  return { isIndoor, indoorArea: isIndoor && area.success ? area.data : null };
}
