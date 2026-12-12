import { Prisma } from "@prisma/client";
import { z } from "zod";

// Event-owned snapshot: no dependency on the organizer retaining a library entry.
// Canonical geometry and direction are separate so editing never reverses twice.
export const activityEventRouteSchema = z.object({
  id: z.string().min(1).max(200), name: z.string().min(1).max(200),
  points: z.array(z.object({ latitude: z.number().finite().min(-90).max(90), longitude: z.number().finite().min(-180).max(180), altitude: z.number().finite().nullable().optional() })).min(2).max(100_000),
  source: z.enum(["community", "imported", "generated"]),
  // Route sport is provenance; the parent event is independently run-only.
  activityType: z.enum(["running", "walking", "hiking", "cycling", "swimming", "strength", "mobility"]).nullable().optional(),
  routeShape: z.string().max(40).nullable().optional(),
  direction: z.enum(["forward", "reverse"]),
  attribution: z.string().max(2000).nullable().optional(),
  preservesWorkoutContext: z.boolean().default(true),
  plannerTargetDistanceM: z.number().finite().min(1000).max(50000).nullable().optional(),
  elevationGainM: z.number().finite().nonnegative().nullable().optional(),
  elevationLossM: z.number().finite().nonnegative().nullable().optional(),
});
export type ActivityEventRoute = z.infer<typeof activityEventRouteSchema>;

// Group membership controls access separately; it does not determine route support.
export function supportsActivityEventRoute(activityType: string | null, kind: string): boolean {
  return activityType === "running" && kind === "scheduled";
}

export function eventRouteVisible(includeDetail: boolean, participantView: boolean): boolean {
  return includeDetail && participantView;
}

// Undefined is deliberately absent: older clients and unrelated edits retain it.
export function activityEventRouteUpdate(route: Prisma.InputJsonValue | null | undefined, activityType: string | null) {
  if (activityType !== "running") return { route: Prisma.DbNull };
  return route === undefined ? {} : { route: route ?? Prisma.DbNull };
}
