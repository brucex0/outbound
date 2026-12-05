import { Prisma } from "@prisma/client";

/** Direct Garmin imports are history-only: never use them as AI evidence, including
 * deterministic state that is later sent to a model. Apple Health is distinct.
 * Explicit null branches preserve native activities and absent JSON source paths.
 */
export function aiEligibleActivityWhere(): Prisma.ActivityWhereInput {
  return { AND: [
    { OR: [{ importSourceKey: null }, { NOT: { importSourceKey: { startsWith: "garmin:" } } }] },
    { OR: [
      { clientData: { equals: Prisma.DbNull } },
      { clientData: { path: ["source", "kind"], equals: Prisma.AnyNull } },
      { clientData: { path: ["source", "kind"], not: "garmin" } },
    ] },
  ] };
}

export function aiEligibleCompletionWhere(): Prisma.WorkoutCompletionWhereInput {
  return { OR: [{ activityId: null }, { activity: { is: aiEligibleActivityWhere() } }] };
}

export function isDirectGarminActivity(activity: { importSourceKey: string | null; clientData: unknown }): boolean {
  if (activity.importSourceKey?.startsWith("garmin:")) return true;
  const data = activity.clientData;
  if (!data || typeof data !== "object" || Array.isArray(data)) return false;
  const source = (data as Record<string, unknown>).source;
  return !!source && typeof source === "object" && !Array.isArray(source)
    && (source as Record<string, unknown>).kind === "garmin";
}

export class GarminActivityAIExclusionError extends Error {
  constructor() { super("Direct Garmin activities cannot be used for personalized coaching."); this.name = "GarminActivityAIExclusionError"; }
}
