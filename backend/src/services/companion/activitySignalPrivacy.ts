import { GARMIN_IOS_CAPABILITY } from "../garmin/rollout.js";
import type { PrismaClient } from "@prisma/client";
import { isDirectGarminActivity } from "../aiActivityPrivacy.js";
import type { CompanionTurnRequest } from "./contracts.js";

type ActivitySignal = { type: string; source?: string; scope: unknown };

function activityId(signal: ActivitySignal): string | undefined {
  if (!signal.scope || typeof signal.scope !== "object" || Array.isArray(signal.scope)) return;
  const id = (signal.scope as Record<string, unknown>).activity_id;
  return typeof id === "string" && id.length > 0 ? id : undefined;
}

/** The canonical activity owns provenance. Include tombstones and iOS UUID casing;
 * never trust a client's generic local-store source as evidence of provenance. */
export async function classifyActivitySignals<T extends ActivitySignal>(prisma: PrismaClient, userId: string, signals: T[]) {
  const completions = signals.filter(signal => signal.type === "activity_completed");
  const ids = [...new Set(completions.map(activityId).filter((id): id is string => !!id))];
  const activities = ids.length ? await prisma.activity.findMany({
    where: { userId, OR: [
      { id: { in: ids, mode: "insensitive" } },
      { clientActivityId: { in: ids, mode: "insensitive" } },
    ] },
    select: { id: true, clientActivityId: true, importSourceKey: true, clientData: true },
  }) : [];
  const resolved = new Set<string>();
  const excluded = new Set<string>();
  for (const activity of activities) {
    for (const id of [activity.id, activity.clientActivityId]) {
      if (!id) continue;
      resolved.add(id.toLowerCase());
      if (isDirectGarminActivity(activity)) excluded.add(id.toLowerCase());
    }
  }
  const isExcluded = (signal: T) => {
    const id = activityId(signal)?.toLowerCase();
    return signal.source === "garmin" || signal.source?.startsWith("garmin:") === true || (!!id && excluded.has(id));
  };
  return {
    safe: signals.filter(signal => !isExcluded(signal)),
    unsafeCompletion: completions.some(signal => {
      const id = activityId(signal)?.toLowerCase();
      return isExcluded(signal) || !id || !resolved.has(id);
    }),
    resolvedCompletion: (signal: T) => signal.type !== "activity_completed"
      || (!!activityId(signal) && resolved.has(activityId(signal)!.toLowerCase())),
  };
}

export function isAutomaticIOSTodayRequest(request: CompanionTurnRequest) {
  return request.conversationKey === "ios-today" && request.surface === "today" && request.task === "adapt_today"
    && request.prompt.startsWith("What is the one most useful thing for me to know about today's training?");
}

export async function sanitizeAutomaticTodayRequest(prisma: PrismaClient, userId: string, request: CompanionTurnRequest): Promise<CompanionTurnRequest> {
  if (!isAutomaticIOSTodayRequest(request)) return request;
  const classified = await classifyActivitySignals(prisma, userId, request.signals);
  if (!classified.unsafeCompletion) return request;
  // Old clients embed summary metrics and names directly into prose. Do not try
  // to redact substrings: replace the whole automatic prompt with trusted intent.
  console.info("[companion] automatic_today_context_suppressed", { reason: "unsafe_activity_completion" });
  return {
    ...request,
    prompt: "What is the one most useful thing for me to know about today's training? Use only the supplied authoritative training state. Recommend the smallest safe adjustment when appropriate, but do not mutate the plan or assume a planned workout was completed.",
    signals: classified.safe.filter(classified.resolvedCompletion),
    recentMessages: [],
    currentEntityIds: [],
  };
}

/** Current import-only clients must not replay pre-boundary aggregate checkpoints. */
export function legacyAssistantConversationKey(capability: string | undefined): string {
  return capability === GARMIN_IOS_CAPABILITY ? `legacy-assistant-${GARMIN_IOS_CAPABILITY}` : "legacy-assistant";
}
