// Local normalized certification exports and iCalendar feeds produce reviewable manifests only.
// No upstream rights, event-year or geometry verification is inferred from feed membership.
import { z } from "zod";
import { manifestSchema, sha256, type Manifest, type YearAssociationInput } from "./domain.js";
const exportedRow = z.object({ certificationId: z.string().min(1).max(200), name: z.string().min(1).max(200), year: z.number().int(),
  city: z.string(), distanceCategory: z.enum(["marathon", "half_marathon"]), sourceUrl: z.string().url(), distanceM: z.number().positive().nullable().optional() }).strict();
export type InventoryCandidate = { manifest: Manifest; year: number; evidence: YearAssociationInput["evidence"] };
export function certificationExport(input: unknown, observedAt: string): InventoryCandidate[] {
  return z.array(exportedRow).max(10000).parse(input).map(row => ({
    manifest: manifestSchema.parse({ courseId: `cert-${sha256(row.sourceUrl + ':' + row.certificationId).slice(0, 32)}`,
      name: row.name, city: row.city, distanceCategory: row.distanceCategory, distanceM: row.distanceM ?? null, sourceUrl: row.sourceUrl,
      provenance: { url: row.sourceUrl, observedAt, note: "Normalized certification candidate; operator must resolve stable event identity before import." },
      rights: { status: "pending", note: "Feed membership grants no geometry redistribution rights." }, access: "unknown", direction: "unverified", geometryVerified: false }),
    year: row.year,
    evidence: { url: row.sourceUrl, observedAt, editionYear: row.year, verified: false, note: "Verify that this certification applies to the named event year before association publication." },
  }));
}
export function calendarInventory(text: string, sourceUrl: string, observedAt: string): InventoryCandidate[] {
  if (Buffer.byteLength(text) > 8000000) throw new Error("inventory_too_large");
  const unfolded = text.replace(/\r?\n[ \t]/g, "");
  const events = [...unfolded.matchAll(/BEGIN:VEVENT\r?\n([\s\S]*?)\r?\nEND:VEVENT/g)];
  if (events.length > 10000) throw new Error("inventory_too_large");
  const result: InventoryCandidate[] = [];
  for (const [, body] of events) {
    const fields = new Map<string, string>();
    for (const line of body.split(/\r?\n/)) { const i = line.indexOf(":"); if (i > 0) fields.set(line.slice(0, i).split(";")[0], line.slice(i + 1).replace(/\\n/g, " ").replace(/\\([,;\\])/g, "$1")); }
    const name = fields.get("SUMMARY") ?? "", date = fields.get("DTSTART") ?? "";
    const category = /half[ -]?marathon/i.test(name) ? "half_marathon" : /\bmarathon\b/i.test(name) ? "marathon" : null;
    if (!category || !/^\d{8}(?:T|$)/.test(date) || !fields.get("LOCATION") || !fields.get("UID")) continue;
    result.push(...certificationExport([{ certificationId: fields.get("UID"), name, year: Number(date.slice(0, 4)), city: fields.get("LOCATION"), distanceCategory: category, sourceUrl: fields.get("URL") ?? sourceUrl }], observedAt));
  }
  return result;
}
