import { z } from "zod";
const correction = (maximum: number) => z.object({ value: z.number().finite().nonnegative().max(maximum), source: z.enum(["manual", "equipmentScan", "onDeviceScan"]), editedAt: z.string().datetime() });
const corrected = z.object({
  manualEdits: z.object({ editedAt: z.string().datetime(), editedFields: z.array(z.enum(["distance", "duration", "calories"])).min(1).max(3) }),
  indoor: z.object({ isIndoor: z.literal(true), correctedTotals: z.object({ distance: correction(500000).optional(), duration: correction(86400).optional(), calories: correction(20000).optional() }) }),
});
/** Explicit equipment/manual corrections can reduce totals. A newer canonical edit still wins. */
export function acceptsIndoorCorrections(incoming: unknown, canonical: unknown, totals: { distanceM?: number; durationSecs?: number; energyKilocalories?: number }): boolean {
  const candidate = corrected.safeParse(incoming);
  if (!candidate.success) return false;
  const prior = z.object({ manualEdits: z.object({ editedAt: z.string().datetime() }).nullable().optional() }).safeParse(canonical);
  const incomingEdit = Date.parse(candidate.data.manualEdits.editedAt);
  if (prior.success && prior.data.manualEdits && Date.parse(prior.data.manualEdits.editedAt) >= incomingEdit) return false;
  const fields = candidate.data.manualEdits.editedFields;
  const metrics = candidate.data.indoor.correctedTotals;
  return fields.every(field => {
    const metric = metrics[field];
    const total = field === "distance" ? totals.distanceM : field === "duration" ? totals.durationSecs : totals.energyKilocalories;
    return metric !== undefined && metric.value === total && Date.parse(metric.editedAt) <= incomingEdit
      && (field !== "duration" || metric.value >= 1 && Number.isInteger(metric.value))
      && (field !== "calories" || Number.isInteger(metric.value));
  });
}
