import { aiEligibleActivityWhere } from "../aiActivityPrivacy.js";
import { planDateExcluded, planAvailability } from "./planAvailability.js";
import { accountTimeZone, accountDateLabel, ACCOUNT_FIRST_WEEKDAY } from "../accountCalendar.js";
import { StatisticsCalendar } from "../statistics/calendar.js";
import { runningPlanReview } from "./runningPlanReview.js";
import { withSessionEffort } from "./sessionEffort.js";
import { protectedEditedWorkouts } from "./persistence.js";
import { computeAthleteTrainingState } from "./athleteState.js";
import { assessPlanFit } from "./planFit.js";
import { getPrismaClient } from "../prisma.js";
import type {
  ActivityForPlanning,
  ActivitySuggestion,
  ActivitySuggestionRelationship,
  ActivitySuggestionResponse,
  ActivitySuggestionSource,
  AthleteTrainingStateSnapshot,
  Modality,
  PlannedWorkoutForState,
  PlanningStatus,
  ReadinessForPlanning,
  TrainingStimulus,
} from "./types.js";
import type { Prisma } from "@prisma/client";
import { canonicalWorkoutSuggestion } from "./workoutEdits.js";

const ALGORITHM_VERSION = "activity-suggestion-v2";

type PlannedWorkoutWithBlocks = Prisma.PlannedWorkoutGetPayload<{
  include: {
    blocks: {
      orderBy: { sortOrder: "asc" };
      include: { steps: { orderBy: { sortOrder: "asc" } } };
    };
  };
}>;

type ActivePlanWithWorkouts = Prisma.TrainingPlanGetPayload<{
  include: {
    goal: true;
    versions: {
      orderBy: { versionNumber: "desc" };
      take: 1;
      include: {
        workouts: {
          orderBy: { scheduledDate: "asc" };
          include: {
            blocks: {
              orderBy: { sortOrder: "asc" };
              include: { steps: { orderBy: { sortOrder: "asc" } } };
            };
          };
        };
      };
    };
  };
}>;

export async function buildActivitySuggestion(
  userId: string,
  planningStatus: PlanningStatus = "stable",
  now: Date = new Date()
): Promise<ActivitySuggestionResponse> {
  const prisma = getPrismaClient();
  return canonicalWorkoutSuggestion(prisma, userId, planningStatus, now);
}

export async function buildBaseActivitySuggestion(
  userId: string,
  planningStatus: PlanningStatus = "stable",
  now: Date = new Date(),
  prisma: Prisma.TransactionClient = getPrismaClient(),
): Promise<ActivitySuggestionResponse> {
  const timeZone = await accountTimeZone(userId, undefined, prisma);
  const accountCalendar = new StatisticsCalendar(timeZone, ACCOUNT_FIRST_WEEKDAY);
  const todayStart = accountDateLabel(now, timeZone);
  const todayInstant = accountCalendar.start(now, "day");
  const tomorrowInstant = accountCalendar.add(todayInstant, 1, "day");
  const [plan, activities, readiness] = await Promise.all([
    prisma.trainingPlan.findFirst({
      where: { userId, status: "active" },
      orderBy: { createdAt: "desc" },
      include: {
        goal: true,
        versions: {
          orderBy: { versionNumber: "desc" },
          take: 1,
          include: {
            workouts: {
              orderBy: { scheduledDate: "asc" },
              include: {
                blocks: {
                  orderBy: { sortOrder: "asc" },
                  include: { steps: { orderBy: { sortOrder: "asc" } } },
                },
              },
            },
          },
        },
      },
    }),
    prisma.activity.findMany({
      where: { AND: aiEligibleActivityWhere(), userId, startedAt: { gte: addDays(now, -28) } },
      orderBy: { startedAt: "desc" },
      select: {
        id: true,
        type: true,
        startedAt: true,
        durationSecs: true,
        distanceM: true,
        avgPace: true,
        avgHeartRate: true,
      },
    }),
    prisma.readinessCheckIn.findFirst({
      where: { userId },
      orderBy: { date: "desc" },
    }),
  ]);

  const typedActivities = await withSessionEffort(prisma, userId, activities as ActivityForPlanning[]);
  const latestVersion = plan?.versions[0] ?? null;
  const protectedEdits = plan && latestVersion ? await protectedEditedWorkouts(prisma, userId, plan.id, latestVersion.id, todayStart) : [];
  const completedPlanToday = plan ? await prisma.plannedWorkout.findMany({
    where: { userId, planVersion: { planId: plan.id }, status: "completed", scheduledDate: todayStart, planVersionId: { not: latestVersion?.id } },
    include: { blocks: { orderBy: { sortOrder: "asc" }, include: { steps: { orderBy: { sortOrder: "asc" } } } } },
  }) : [];
  const workouts = [...protectedEdits, ...completedPlanToday, ...(latestVersion?.workouts ?? [])]
    .filter((workout) => workout.status !== "superseded").sort((a, b) => a.scheduledDate.getTime() - b.scheduledDate.getTime());
  const plannedWorkouts = workouts.map(plannedWorkoutForState);
  const latestReadiness = readiness ? readinessForPlanning(readiness) : undefined;
  const athleteState = computeAthleteTrainingState({
    activities: typedActivities,
    plannedWorkouts,
    readiness: latestReadiness ? [latestReadiness] : [],
    now,
  });
  const todayActivities = typedActivities.filter(
    (activity) => activity.startedAt >= todayInstant && activity.startedAt < tomorrowInstant
  );
  const todayWorkout = workouts.find(
    (workout) =>
      sameDay(workout.scheduledDate, todayStart) &&
      workout.status === "planned" && !((workout.prescription as Record<string, unknown>)?.optional === true)
  );
  const base = baseResponse({
    now,
    validFor: todayStart,
    validUntil: tomorrowInstant,
    planningStatus,
    planVersionId: latestVersion?.id ?? null,
    planContext: plan
      ? {
          planId: plan.id,
          planVersionId: latestVersion?.id ?? null,
          title: planTitleFromGoal(plan.goal.type),
        }
      : null,
    activities: typedActivities,
  });
  base.runningPlanReview = runningPlanReview(latestVersion?.engineDecision);

  if (plan && planDateExcluded(plan.goal.constraints, todayStart)) {
    const paused = planAvailability(plan.goal.constraints).paused;
    return { ...base, status: "restRecommended", source: "recovery", relationship: "rest", primary: null, alternates: [],
      guideLine: paused ? "Your plan is paused. Resume from Plan Details when you are ready; missed workouts will not be caught up." : "You marked today unavailable. Your plan continues after this break without catch-up workouts.",
      decision: { algorithmVersion: ALGORITHM_VERSION, reasons: [paused ? "plan_paused" : "temporarily_unavailable"], safetyFlags: [] } };
  }

  if (latestReadiness?.illnessOrPain) {
    return {
      ...base,
      status: "restRecommended",
      source: "recovery",
      relationship: "rest",
      primary: null,
      alternates: [],
      guideLine: "Rest is the training decision today. Wait until pain or illness clears before adding load.",
      decision: {
        algorithmVersion: ALGORITHM_VERSION,
        reasons: ["pain_or_illness_flagged"],
        safetyFlags: ["pain_or_illness"],
      },
    };
  }

  if (plan && todayWorkout) {
    const planFit = assessPlanFit({
      activities: typedActivities,
      athleteState,
      workout: plannedWorkoutForState(todayWorkout),
      readiness: latestReadiness,
      now,
    });

    // Activity presence is not completion of this slot. Preserve the issued plan
    // until an explicit Apply changes it or a linked completion closes it.
    const recoveryRecommended = planFit.action === "recover" || shouldSoftenToday(todayWorkout, athleteState, latestReadiness);
    const changeRecommended = recoveryRecommended && !(todayWorkout.stimulus === "recovery" && todayWorkout.durationSeconds <= 30 * 60
      && todayWorkout.distanceMeters == null && todayWorkout.targetCalories == null);
    const caution = "Recovery is recommended today. The planned workout has not changed. Use Change workout to choose a recovery session or skip today; avoid the hard session while recovery is needed.";
    const why = recoveryRecommended
      ? `${changeRecommended ? caution : "Keep this recovery session very easy, or choose rest if needed."} ${planFit.explanation}`
      : todayActivities.length > 0
        ? `You logged ${formatActivitySummary(todayActivities)} today, but this planned session is still incomplete.`
        : "This is today's planned session.";
    if (recoveryRecommended) console.info("[planning] today_plan_preserved", { result: "recovery_change_recommended" });

    return responseWithPrimary({
      base,
      source: "plan",
      relationship: "todayPlannedWorkout",
      primary: plannedWorkoutSuggestion(
        todayWorkout,
        why,
        athleteState,
        typedActivities,
        latestReadiness
      ),
      alternates: [],
      guideLine: recoveryRecommended ? changeRecommended ? caution : "Keep this recovery session very easy, or choose rest if needed." : "This is the next planned step. Keep the effort matched to the prescription.",
      reasons: ["active_plan_present", "today_planned_workout", ...(todayActivities.length > 0 ? ["unlinked_activity_logged_today"] : []), ...(recoveryRecommended ? ["recovery_advised"] : []), ...(changeRecommended ? ["recovery_change_recommended"] : []), ...planFit.reasons],
      safetyFlags: recoveryRecommended ? [...new Set([...planFit.safetyFlags, ...(athleteState.fatigueRisk === "low" ? [] : [`fatigue_${athleteState.fatigueRisk}`])])] : [],
    });
  }

  const completedTodayWorkout = workouts.find((workout) => sameDay(workout.scheduledDate, todayStart) && workout.status === "completed"
    && (workout.prescription as Record<string, unknown>)?.optional !== true);
  if (plan && completedTodayWorkout) {
    console.info("[planning] planned_workout_complete", { result: "complete", source: "active_plan" });
    return { ...base, status: "restRecommended", source: "plan", relationship: "rest", primary: null, alternates: [],
      guideLine: "Planned workout complete. Rest is enough today.",
      decision: { algorithmVersion: ALGORITHM_VERSION, reasons: ["active_plan_present", "planned_workout_completed_today"], safetyFlags: [] },
    };
  }

  if (todayActivities.length > 0) {
    return responseWithPrimary({
      base,
      source: "recovery",
      relationship: "optionalRecovery",
      primary: archetypeSuggestion("recovery-walk-20", "You already trained today, so this is optional recovery movement."),
      alternates: [],
      guideLine: "The main work is already logged. Keep anything else genuinely easy.",
      reasons: ["activity_already_completed_today", ...(plan ? ["active_plan_present"] : ["no_active_plan"])],
    });
  }

  if (plan) {
    console.info("[planning] scheduled_rest_day", { result: "rest_recommended", source: "active_plan" });
    return {
      ...base,
      status: "restRecommended",
      source: "plan",
      relationship: "rest",
      primary: null,
      alternates: [],
      guideLine: "No required workout is scheduled today. Take the rest day; your next planned workout stays on its scheduled date.",
      decision: {
        algorithmVersion: ALGORITHM_VERSION,
        reasons: ["active_plan_present", "no_today_workout", "scheduled_rest_day"],
        safetyFlags: [],
      },
    };
  }

  const noPlan = chooseNoPlanSuggestion(typedActivities, athleteState, latestReadiness, now);
  return responseWithPrimary({
    base,
    source: noPlan.source,
    relationship: "noPlanSuggestion",
    primary: noPlan.primary,
    alternates: noPlan.alternates,
    guideLine: noPlan.guideLine,
    reasons: noPlan.reasons,
    safetyFlags: noPlan.safetyFlags,
  });
}

function chooseNoPlanSuggestion(
  activities: ActivityForPlanning[],
  athleteState: AthleteTrainingStateSnapshot,
  readiness: ReadinessForPlanning | undefined,
  now: Date
): {
  source: ActivitySuggestionSource;
  primary: ActivitySuggestion;
  alternates: ActivitySuggestion[];
  guideLine: string;
  reasons: string[];
  safetyFlags: string[];
} {
  const latestActivity = activities[0];
  const baselineMinutes = athleteState.fourWeekAvgMinutes;
  const recentSessions = activities.filter((activity) => activity.startedAt >= addDays(now, -7)).length;
  const preferredModality = preferredModalityFrom(activities);
  const lowReadiness = readiness && (readiness.energy <= 2 || readiness.stress >= 4 || readiness.soreness >= 4);

  if (athleteState.fatigueRisk === "high" || lowReadiness) {
    const primary = archetypeSuggestion(
      preferredModality === "bike" ? "recovery-spin-25" : "recovery-run-25",
      "Recent load or readiness points toward recovery rather than harder training."
    );
    return {
      source: "recovery",
      primary,
      alternates: [archetypeSuggestion("recovery-walk-20", "Use this if running or riding feels like too much today.")],
      guideLine: "Make this restorative. The goal is absorbing work, not adding stress.",
      reasons: ["recovery_bias", `fatigue_${athleteState.fatigueRisk}`],
      safetyFlags: athleteState.fatigueRisk === "high" ? ["high_fatigue"] : [],
    };
  }

  if (!latestActivity || baselineMinutes < 45 || recentSessions === 0) {
    return {
      source: "adaptive",
      primary: archetypeSuggestion("walk-run-return-25", "This is a proven return-to-running structure for rebuilding rhythm."),
      alternates: [archetypeSuggestion("easy-walk-25", "Keep it all walking if the jog intervals feel like too much.")],
      guideLine: "Use a walk-run structure today. It gives you real aerobic work without pretending this needs to be a full run.",
      reasons: ["low_or_missing_baseline", "walk_run_return"],
      safetyFlags: [],
    };
  }

  if (
    preferredModality === "run" &&
    baselineMinutes >= 90 &&
    recentSessions >= 3 &&
    readiness &&
    readiness.energy >= 4 &&
    readiness.stress <= 2 &&
    athleteState.fatigueRisk === "low"
  ) {
    return {
      source: "adaptive",
      primary: archetypeSuggestion("easy-run-strides-30", "You have enough recent consistency for easy running with a small relaxed speed touch."),
      alternates: [archetypeSuggestion("easy-run-30", "Use this if you want the same aerobic benefit without strides.")],
      guideLine: "Keep the strides relaxed. They should feel smooth, not like intervals.",
      reasons: ["consistent_recent_running", "readiness_good", "strides_eligible"],
      safetyFlags: [],
    };
  }

  if (preferredModality === "bike") {
    return {
      source: "adaptive",
      primary: archetypeSuggestion("easy-ride-35", "Your recent activity supports a straightforward aerobic ride."),
      alternates: [archetypeSuggestion("recovery-spin-25", "Use this if your legs feel heavier than expected.")],
      guideLine: "Keep the ride smooth and aerobic. You should finish feeling like you could do a little more.",
      reasons: ["bike_preference", "baseline_supports_easy_aerobic"],
      safetyFlags: [],
    };
  }

  return {
    source: "adaptive",
    primary: archetypeSuggestion("easy-run-30", "Your recent activity supports a simple aerobic run."),
    alternates: [archetypeSuggestion("walk-run-return-25", "Use this if you want a gentler structure today.")],
    guideLine: "Keep this conversational. The value is aerobic time, not proving fitness today.",
    reasons: ["baseline_supports_easy_aerobic", "no_active_plan"],
    safetyFlags: [],
  };
}

function plannedWorkoutSuggestion(
  workout: PlannedWorkoutWithBlocks,
  why: string,
  athleteState: AthleteTrainingStateSnapshot,
  activities: ActivityForPlanning[],
  readiness?: ReadinessForPlanning
): ActivitySuggestion {
  const steps = workout.targetCalories ? [] : workout.blocks.flatMap((block) =>
    block.steps.length > 0
      ? block.steps.map((step) => step.label)
      : [`${titleCase(block.blockType)}${block.durationSeconds ? `, ${minutesLabel(block.durationSeconds)}` : ""}`]
  );

  return {
    id: `planned-${workout.id}`,
    title: workout.title,
    modality: toModality(workout.modality),
    stimulus: toStimulus(workout.stimulus),
    durationMinutes: Math.max(1, Math.round(workout.durationSeconds / 60)),
    durationSeconds: workout.durationSeconds,
    distanceMeters: workout.distanceMeters,
    targetCalories: workout.targetCalories,
    effortLabel: effortLabelFor(workout.stimulus),
    intensityModel: toIntensityModel(workout.intensityModel),
    intensityTarget: jsonObject(workout.intensityTarget),
    why: plannedWorkoutReason(workout, why, athleteState, activities, readiness),
    steps: workout.targetCalories ? [] : (steps.length > 0 ? steps : [workout.title]),
    startLabel: startLabelFor(workout.modality),
    plannedWorkoutId: workout.id,
    archetypeId: null,
    runWalk: (workout.prescription as Record<string, unknown>)?.runWalk === true,
    optional: (workout.prescription as Record<string, unknown>)?.optional === true,
  };
}

function plannedWorkoutReason(
  workout: PlannedWorkoutWithBlocks,
  fallback: string,
  athleteState: AthleteTrainingStateSnapshot,
  activities: ActivityForPlanning[],
  readiness?: ReadinessForPlanning
): string {
  const planFit = assessPlanFit({
    activities,
    athleteState,
    readiness,
    now: new Date(),
  });
  const recentMinutes = Math.round(activities
    .filter((activity) => activity.startedAt >= addDays(new Date(), -7))
    .reduce((sum, activity) => sum + (activity.durationSecs ?? 0), 0) / 60);
  const recentDistanceKm = activities
    .filter((activity) => activity.startedAt >= addDays(new Date(), -7))
    .reduce((sum, activity) => sum + (activity.distanceM ?? 0), 0) / 1000;
  const loadComparison = athleteState.fourWeekAvgMinutes > 0
    ? `${recentMinutes} min in the last 7 days versus a ${athleteState.fourWeekAvgMinutes} min four-week weekly average`
    : `${recentMinutes} min in the last 7 days`;
  const distance = recentDistanceKm > 0 ? `, including ${recentDistanceKm.toFixed(1)} km` : "";
  const readinessText = readiness
    ? ` Your latest check-in is energy ${readiness.energy}/5, soreness ${readiness.soreness}/5, and stress ${readiness.stress}/5.`
    : " No readiness check-in is available, so the plan prescription is being used as the baseline.";
  const stimulusText = stimulusReason(workout.stimulus);
  return `${fallback} It is a ${stimulusText} chosen for the active plan. Your current training signal is ${loadComparison}${distance}, with fatigue risk ${athleteState.fatigueRisk}. ${planFit.explanation}${readinessText}`;
}

function formatActivitySummary(activities: ActivityForPlanning[]): string {
  const distanceKm = activities.reduce((sum, activity) => sum + (activity.distanceM ?? 0), 0) / 1_000;
  const minutes = Math.round(activities.reduce((sum, activity) => sum + (activity.durationSecs ?? 0), 0) / 60);
  const count = activities.length;
  if (distanceKm > 0 && minutes > 0) return `${distanceKm.toFixed(1)} km across ${count} session${count === 1 ? "" : "s"} (${minutes} min)`;
  return `${count} session${count === 1 ? "" : "s"}`;
}

function stimulusReason(stimulus: string): string {
  switch (stimulus) {
    case "easyAerobic": return "low-stress aerobic session";
    case "longEndurance": return "longer endurance session";
    case "threshold": return "controlled quality session";
    case "speed": return "short speed-focused session";
    case "recovery": return "recovery session";
    case "mobility": return "mobility-focused recovery session";
    case "strength": return "strength session";
    default: return "plan-specific session";
  }
}

function archetypeSuggestion(id: string, why: string): ActivitySuggestion {
  const archetype = ARCHETYPES[id];
  if (!archetype) {
    throw new Error(`Unknown activity suggestion archetype: ${id}`);
  }
  return {
    ...archetype,
    why,
    plannedWorkoutId: null,
    archetypeId: id,
  };
}

/** Reviewed recovery archetypes keep a one-off alternative easy without inventing a training plan. */
export function dailyConstraintAlternative(primary: ActivitySuggestion, choice: "tired" | "sore" | "shortOnTime"): ActivitySuggestion {
  const alternative = archetypeSuggestion(primary.modality === "bike" ? "recovery-spin-25" : "recovery-walk-20", primary.why);
  if (choice !== "shortOnTime" && alternative.durationMinutes < primary.durationMinutes) return alternative;
  const minutes = Math.max(5, Math.floor(primary.durationMinutes * .7 / 5) * 5);
  const movement = primary.modality === "bike" ? "easy spin" : "relaxed walk";
  return {
    ...alternative, id: `${alternative.id}-${minutes}`, title: `${minutes} min ${primary.modality === "bike" ? "recovery spin" : "recovery walk"}`,
    durationMinutes: minutes, steps: [`${minutes} min ${movement}`],
  };
}

const ARCHETYPES: Record<string, Omit<ActivitySuggestion, "why" | "plannedWorkoutId" | "archetypeId">> = {
  "recovery-walk-20": {
    id: "recovery-walk-20",
    title: "20 min recovery walk",
    modality: "walk",
    stimulus: "recovery",
    durationMinutes: 20,
    effortLabel: "Very easy",
    intensityModel: "rpe",
    intensityTarget: { min: 1, max: 2 },
    steps: ["20 min relaxed walk"],
    startLabel: "Start walk",
    optional: true,
  },
  "easy-walk-25": {
    id: "easy-walk-25",
    title: "25 min brisk walk",
    modality: "walk",
    stimulus: "easyAerobic",
    durationMinutes: 25,
    effortLabel: "Easy",
    intensityModel: "rpe",
    intensityTarget: { min: 2, max: 4 },
    steps: ["5 min easy walk", "15 min purposeful walk", "5 min easy finish"],
    startLabel: "Start walk",
    optional: false,
  },
  "walk-run-return-25": {
    id: "walk-run-return-25",
    title: "25 min walk-run return",
    modality: "run",
    stimulus: "easyAerobic",
    durationMinutes: 25,
    effortLabel: "Gentle",
    intensityModel: "rpe",
    intensityTarget: { min: 2, max: 4 },
    steps: ["5 min walk", "6 x 1 min jog / 2 min walk", "2 min easy walk finish"],
    startLabel: "Start walk-run",
    optional: false,
  },
  "recovery-run-25": {
    id: "recovery-run-25",
    title: "25 min recovery run",
    modality: "run",
    stimulus: "recovery",
    durationMinutes: 25,
    effortLabel: "Very easy",
    intensityModel: "rpe",
    intensityTarget: { min: 2, max: 3 },
    steps: ["5 min easy warmup", "15 min very easy jog", "5 min easy cooldown"],
    startLabel: "Start run",
    optional: true,
  },
  "easy-run-30": {
    id: "easy-run-30",
    title: "30 min easy run",
    modality: "run",
    stimulus: "easyAerobic",
    durationMinutes: 30,
    effortLabel: "Conversational",
    intensityModel: "rpe",
    intensityTarget: { min: 3, max: 4 },
    steps: ["5 min easy warmup", "20 min relaxed run", "5 min easy cooldown"],
    startLabel: "Start run",
    optional: false,
  },
  "easy-run-strides-30": {
    id: "easy-run-strides-30",
    title: "30 min easy run + strides",
    modality: "run",
    stimulus: "speed",
    durationMinutes: 30,
    effortLabel: "Easy with relaxed speed",
    intensityModel: "rpe",
    intensityTarget: { min: 3, max: 6 },
    steps: ["20 min easy run", "4 x 20 sec relaxed strides with easy walk back", "5 min easy cooldown"],
    startLabel: "Start run",
    optional: false,
  },
  "easy-ride-35": {
    id: "easy-ride-35",
    title: "35 min easy ride",
    modality: "bike",
    stimulus: "easyAerobic",
    durationMinutes: 35,
    effortLabel: "Smooth aerobic",
    intensityModel: "rpe",
    intensityTarget: { min: 3, max: 4 },
    steps: ["5 min easy spin", "25 min smooth aerobic riding", "5 min easy cooldown"],
    startLabel: "Start ride",
    optional: false,
  },
  "recovery-spin-25": {
    id: "recovery-spin-25",
    title: "25 min recovery spin",
    modality: "bike",
    stimulus: "recovery",
    durationMinutes: 25,
    effortLabel: "Very easy",
    intensityModel: "rpe",
    intensityTarget: { min: 1, max: 3 },
    steps: ["25 min light spin, relaxed cadence"],
    startLabel: "Start ride",
    optional: true,
  },
};

function responseWithPrimary(params: {
  base: ActivitySuggestionResponse;
  source: ActivitySuggestionSource;
  relationship: ActivitySuggestionRelationship;
  primary: ActivitySuggestion;
  alternates: ActivitySuggestion[];
  guideLine: string;
  reasons: string[];
  safetyFlags?: string[];
}): ActivitySuggestionResponse {
  return {
    ...params.base,
    status: "suggested",
    source: params.source,
    relationship: params.relationship,
    primary: params.primary,
    alternates: params.alternates,
    guideLine: params.guideLine,
    decision: {
      algorithmVersion: ALGORITHM_VERSION,
      reasons: params.reasons,
      safetyFlags: params.safetyFlags ?? [],
    },
  };
}

function baseResponse(params: {
  now: Date;
  validFor: Date;
  validUntil: Date;
  planningStatus: PlanningStatus;
  planVersionId: string | null;
  planContext: ActivitySuggestionResponse["planContext"];
  activities: ActivityForPlanning[];
}): ActivitySuggestionResponse {
  const latestActivity = params.activities[0];
  const validFor = params.validFor;
  return {
    status: "noSuggestion",
    source: "adaptive",
    relationship: "noPlanSuggestion",
    primary: null,
    alternates: [],
    guideLine: "No activity suggestion is available yet.",
    planningStatus: params.planningStatus,
    generatedAt: params.now.toISOString(),
    validForDate: validFor.toISOString().slice(0, 10),
    validUntil: params.validUntil.toISOString(),
    planVersionId: params.planVersionId,
    planContext: params.planContext,
    activityWatermark: {
      lastActivityId: latestActivity?.id ?? null,
      lastActivityStartedAt: latestActivity?.startedAt.toISOString() ?? null,
    },
    decision: {
      algorithmVersion: ALGORITHM_VERSION,
      reasons: [],
      safetyFlags: [],
    },
  };
}

function planTitleFromGoal(type: string): string {
  switch (type) {
    case "race":
      return "Race plan";
    case "comeback":
      return "Comeback plan";
    case "strength":
      return "Strength plan";
    default:
      return "Training plan";
  }
}

function shouldSoftenToday(
  workout: PlannedWorkoutWithBlocks,
  athleteState: AthleteTrainingStateSnapshot,
  readiness?: ReadinessForPlanning
): boolean {
  if (athleteState.fatigueRisk === "high") return true;
  if (!readiness) return false;
  const hard = workout.isKeyWorkout || ["threshold", "speed", "longEndurance"].includes(workout.stimulus);
  return hard && (readiness.energy <= 2 || readiness.stress >= 4 || readiness.soreness >= 4);
}

function plannedWorkoutForState(workout: PlannedWorkoutWithBlocks): PlannedWorkoutForState {
  return {
    id: workout.id,
    prescription: workout.prescription,
    scheduledDate: workout.scheduledDate,
    modality: workout.modality,
    stimulus: workout.stimulus,
    durationSeconds: workout.durationSeconds,
    distanceMeters: workout.distanceMeters,
    targetCalories: workout.targetCalories,
    isKeyWorkout: workout.isKeyWorkout,
    status: workout.status,
  };
}

function readinessForPlanning(readiness: {
  date: Date;
  energy: number;
  soreness: number;
  sleepQuality: number;
  stress: number;
  motivation: number;
  illnessOrPain: boolean;
}): ReadinessForPlanning {
  return {
    date: readiness.date,
    energy: readiness.energy,
    soreness: readiness.soreness,
    sleepQuality: readiness.sleepQuality,
    stress: readiness.stress,
    motivation: readiness.motivation,
    illnessOrPain: readiness.illnessOrPain,
  };
}

function preferredModalityFrom(activities: ActivityForPlanning[]): Modality {
  const counts = new Map<Modality, number>();
  for (const activity of activities) {
    const modality = modalityForActivityType(activity.type);
    if (!modality) continue;
    counts.set(modality, (counts.get(modality) ?? 0) + 1);
  }
  return [...counts.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] ?? "run";
}

function modalityForActivityType(type: string): Modality | null {
  const normalized = type.toLowerCase();
  if (normalized.includes("walk")) return "walk";
  if (normalized.includes("hik")) return "walk";
  if (normalized.includes("bike") || normalized.includes("cycl")) return "bike";
  if (normalized.includes("swim")) return "swim";
  if (normalized.includes("strength")) return "strength";
  if (normalized.includes("mobility") || normalized.includes("flexibility") || normalized.includes("yoga")) return "mobility";
  if (normalized.includes("run")) return "run";
  return null;
}

function toModality(value: string): Modality {
  switch (value) {
    case "walk":
    case "bike":
    case "swim":
    case "strength":
    case "hiit":
    case "skate":
    case "mobility":
    case "run":
      return value;
    default:
      throw new Error(`Unsupported planned workout modality: ${value}`);
  }
}

function toStimulus(value: string): TrainingStimulus {
  switch (value) {
    case "longEndurance":
    case "threshold":
    case "speed":
    case "strength":
    case "hypertrophy":
    case "power":
    case "skill":
    case "recovery":
    case "mobility":
      return value;
    default:
      return "easyAerobic";
  }
}

function toIntensityModel(value: string): ActivitySuggestion["intensityModel"] {
  switch (value) {
    case "pace":
    case "heartRate":
    case "power":
    case "open":
      return value;
    default:
      return "rpe";
  }
}

function effortLabelFor(stimulus: string): string {
  switch (stimulus) {
    case "threshold":
      return "Controlled hard";
    case "speed":
      return "Fast but relaxed";
    case "longEndurance":
      return "Easy endurance";
    case "recovery":
    case "mobility":
      return "Very easy";
    default:
      return "Conversational";
  }
}

function startLabelFor(modality: string): string {
  switch (modality) {
    case "bike":
      return "Start ride";
    case "walk":
      return "Start walk";
    default:
      return "Start run";
  }
}

function jsonObject(value: Prisma.JsonValue | null): Record<string, unknown> | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  return value as Record<string, unknown>;
}

function minutesLabel(seconds: number): string {
  return `${Math.max(1, Math.round(seconds / 60))} min`;
}

function titleCase(value: string): string {
  return value.replace(/(^|\s|-)\S/g, (char) => char.toUpperCase());
}

function startOfDay(date: Date): Date {
  const result = new Date(date);
  result.setHours(0, 0, 0, 0);
  return result;
}

function addDays(date: Date, days: number): Date {
  const result = new Date(date);
  result.setDate(result.getDate() + days);
  return result;
}

function sameDay(left: Date, right: Date): boolean {
  return left.toISOString().slice(0, 10) === right.toISOString().slice(0, 10);
}
