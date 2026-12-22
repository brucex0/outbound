import { z } from "zod";
const correction = (maximum: number) => z.object({ value: z.number().finite().nonnegative().max(maximum), source: z.enum(["manual", "equipmentScan", "onDeviceScan"]), editedAt: z.string().datetime() });
const correctionSchemas = {
  distance: correction(500000), duration: correction(86400), calories: correction(20000),
  elevation: correction(100000).extend({ source: z.literal("manual") }),
};
const manualEdits = z.object({ editedAt: z.string().datetime(), editedFields: z.array(z.string()).min(1) });
const snapshot = z.object({ manualEdits,
  indoor: z.object({ isIndoor: z.literal(true), correctedTotals: z.record(z.unknown()) }),
});
const corrected = z.object({
  manualEdits: manualEdits.extend({ editedFields: z.array(z.enum(["distance", "duration", "calories", "elevation"])).min(1).max(4) }),
  indoor: z.object({ isIndoor: z.literal(true), correctedTotals: z.object({ distance: correctionSchemas.distance.optional(), duration: correctionSchemas.duration.optional(), calories: correctionSchemas.calories.optional(), elevation: correctionSchemas.elevation.optional() }) }),
});
type ActivityTotals = { distanceM?: number | null; durationSecs?: number | null; energyKilocalories?: number | null; elevationM?: number | null };
const totalKeys = { distance: "distanceM", duration: "durationSecs", calories: "energyKilocalories", elevation: "elevationM" } as const;
type MetricField = keyof typeof totalKeys;
function isMetricField(field: string): field is MetricField { return Object.hasOwn(totalKeys, field); }
function savedMetricMatches(field: MetricField, data: z.infer<typeof snapshot>, totals: ActivityTotals): boolean {
  const metric = correctionSchemas[field].safeParse(data.indoor.correctedTotals[field]);
  return metric.success
    && metric.data.value === totals[totalKeys[field]] && Date.parse(metric.data.editedAt) <= Date.parse(data.manualEdits.editedAt)
    && (field !== "duration" || metric.data.value >= 1 && Number.isInteger(metric.data.value))
    && (field !== "calories" || Number.isInteger(metric.data.value));
}
function validMetric(field: MetricField, data: z.infer<typeof snapshot>, totals: ActivityTotals): boolean {
  return data.manualEdits.editedFields.includes(field) && savedMetricMatches(field, data, totals);
}

/** A title or gear edit may replace the edited fields while retaining corrected totals. */
export function hasSavedEquipmentCorrection(metadata: unknown, totals: ActivityTotals): boolean {
  const data = snapshot.safeParse(metadata);
  return data.success && (["distance", "duration", "calories"] as const).some(field =>
    savedMetricMatches(field, data.data, totals));
}

function newerMetric(field: MetricField, candidate: z.infer<typeof snapshot>, prior: z.infer<typeof snapshot>, canonicalTotals: ActivityTotals, allowIdentical = false): boolean {
  if (!validMetric(field, prior, canonicalTotals)) return true;
  const incomingMetric = correctionSchemas[field].safeParse(candidate.indoor.correctedTotals[field]);
  const priorMetric = correctionSchemas[field].safeParse(prior.indoor.correctedTotals[field]);
  // An unrelated later edit must not make stale per-field provenance authoritative.
  if (!incomingMetric.success || !priorMetric.success) return false;
  const incomingTime = Date.parse(incomingMetric.data.editedAt);
  const priorTime = Date.parse(priorMetric.data.editedAt);
  return incomingTime > priorTime || allowIdentical && incomingTime === priorTime
    && incomingMetric.data.value === priorMetric.data.value;
}
/** Explicit equipment/manual corrections can reduce totals. A newer canonical edit still wins. */
export function acceptsIndoorCorrections(incoming: unknown, canonical: unknown, totals: ActivityTotals, canonicalTotals: ActivityTotals): boolean {
  const candidate = corrected.safeParse(incoming);
  if (!candidate.success) return false;
  const prior = z.object({ manualEdits: z.object({ editedAt: z.string().datetime() }).nullable().optional() }).safeParse(canonical);
  const incomingEdit = Date.parse(candidate.data.manualEdits.editedAt);
  if (prior.success && prior.data.manualEdits && Date.parse(prior.data.manualEdits.editedAt) >= incomingEdit) return false;
  const fields = candidate.data.manualEdits.editedFields;
  const metrics = candidate.data.indoor.correctedTotals;
  const priorSnapshot = snapshot.safeParse(canonical);
  return fields.every(field => {
    const metric = metrics[field];
    const total = totals[totalKeys[field]];
    return metric !== undefined && metric.value === total && Date.parse(metric.editedAt) <= incomingEdit
      // Cross-session edits can carry an unchanged historical elevation correction.
      && (field !== "elevation" || !priorSnapshot.success || newerMetric(field, candidate.data, priorSnapshot.data, canonicalTotals, true))
      && (field !== "duration" || metric.value >= 1 && Number.isInteger(metric.value))
      && (field !== "calories" || Number.isInteger(metric.value));
  });
}

/** Keep corrected scalars and provenance coherent when protecting an existing elevation edit. */
export function retainedIndoorElevation(incoming: unknown, canonical: unknown, totals: ActivityTotals, canonicalTotals: ActivityTotals) {
  const prior = snapshot.safeParse(canonical);
  if (!prior.success || !validMetric("elevation", prior.data, canonicalTotals)) return null;
  const candidate = snapshot.safeParse(incoming);
  const accepted = candidate.success && Date.parse(candidate.data.manualEdits.editedAt) > Date.parse(prior.data.manualEdits.editedAt)
    ? candidate.data : null;
  const acceptedFields = new Set(accepted?.manualEdits.editedFields.filter(isMetricField)
    .filter(field => validMetric(field, accepted, totals) && newerMetric(field, accepted, prior.data, canonicalTotals)) ?? []);
  const retainedTotals: ActivityTotals & { avgPace?: number | null } = {};
  for (const field of prior.data.manualEdits.editedFields.filter(isMetricField)) {
    if (!acceptedFields.has(field) && validMetric(field, prior.data, canonicalTotals)) {
      retainedTotals[totalKeys[field]] = canonicalTotals[totalKeys[field]];
    }
  }
  if (retainedTotals.distanceM !== undefined || retainedTotals.durationSecs !== undefined) {
    const distanceM = retainedTotals.distanceM ?? totals.distanceM ?? canonicalTotals.distanceM;
    const durationSecs = retainedTotals.durationSecs ?? totals.durationSecs ?? canonicalTotals.durationSecs;
    retainedTotals.avgPace = distanceM && durationSecs ? durationSecs * 1000 / distanceM : null;
  }
  const priorData = canonical as Record<string, unknown>;
  const incomingData = incoming && typeof incoming === "object" ? incoming as Record<string, unknown> : {};
  const priorIndoor = priorData.indoor as Record<string, unknown>;
  const incomingIndoor = incomingData.indoor && typeof incomingData.indoor === "object" ? incomingData.indoor as Record<string, unknown> : {};
  const priorTotals = priorIndoor.correctedTotals as Record<string, unknown>;
  const acceptedMetrics = accepted?.indoor.correctedTotals;
  return { totals: retainedTotals, clientData: { ...priorData, ...incomingData,
    indoor: { ...priorIndoor, ...incomingIndoor, isIndoor: true, correctedTotals: { ...priorTotals,
      ...Object.fromEntries([...acceptedFields].map(field => [field, acceptedMetrics?.[field]])) } },
    manualEdits: { editedAt: accepted?.manualEdits.editedAt ?? prior.data.manualEdits.editedAt,
      editedFields: [...new Set([...prior.data.manualEdits.editedFields, ...(accepted?.manualEdits.editedFields ?? [])])] },
  } };
}

/** Validate the new optional elevation extension on initial uploads as well as dedup. */
export function validIndoorElevation(incoming: unknown, totals: ActivityTotals): boolean {
  if (!incoming || typeof incoming !== "object") return true;
  const metadata = incoming as Record<string, unknown>;
  const indoor = metadata.indoor && typeof metadata.indoor === "object" ? metadata.indoor as Record<string, unknown> : {};
  const metrics = indoor.correctedTotals && typeof indoor.correctedTotals === "object" ? indoor.correctedTotals as Record<string, unknown> : {};
  const manual = metadata.manualEdits && typeof metadata.manualEdits === "object" ? metadata.manualEdits as Record<string, unknown> : {};
  const hasElevation = metrics.elevation != null
    || Array.isArray(manual.editedFields) && manual.editedFields.includes("elevation");
  if (!hasElevation) return true;
  const candidate = snapshot.safeParse(incoming);
  return candidate.success && validMetric("elevation", candidate.data, totals);
}
