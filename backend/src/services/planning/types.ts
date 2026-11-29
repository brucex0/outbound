import type { TrainingPlanRecommendation } from "../trainingPlans.js";

export type Modality =
  | "run"
  | "walk"
  | "bike"
  | "swim"
  | "strength"
  | "hiit"
  | "skate"
  | "mobility";

export type TrainingStimulus =
  | "easyAerobic"
  | "longEndurance"
  | "threshold"
  | "speed"
  | "strength"
  | "hypertrophy"
  | "power"
  | "skill"
  | "recovery"
  | "mobility";

export type PlanningEventType =
  | "activityCompleted"
  | "workoutSkipped"
  | "readinessSubmitted"
  | "goalUpdated"
  | "scheduleUpdated"
  | "weeklyRollover"
  | "manualRebuild"
  | "planReviewRequested"
  | "healthImportCompleted"
  | "painFlagged"
  | "workoutMissed"
  | "dailyReview";

export type PlanningStatus = "stable" | "reassessing" | "updated" | "needsAttention";

export type TrainingPlanPhase = "base" | "build" | "sharpen" | "taper" | "recovery" | "maintenance";

export type PrimaryMotivation = "generalFitness" | "consistency" | "performance" | "weightLoss" | "weightMaintenance";

export type RunGoalType = "time" | "distance" | "calories";

export interface CreateTrainingGoalInput {
  intakeBaseline?: import("./intakeBaseline.js").IntakeBaseline;
  runningBenchmark?: unknown;
  type: string;
  activities: Modality[];
  baselineContext?: "startingOut" | "currentlyActive" | "returningAfterBreak";
  targetDate?: string | null;
  targetDistanceMeters?: number | null;
  targetEventName?: string | null;
  eventIntent?: "finish" | "perform" | "targetTime" | null;
  targetTimeSeconds?: number | null;
  reviewHorizonWeeks?: 4 | 8 | 12 | null;
  successSignal?: string | null;
  goalDescription?: string | null;
  intakeContextVersion?: string | null;
  priority?: string;
  preferredDays?: string[];
  preferredLongSessionDay?: string | null;
  daysPerWeekTarget?: number;
  maxSessionMinutes?: number;
  weekdaySessionMinutes?: Record<string, number>;
  enduranceContext?: import("./eventConstraints.js").EnduranceContext;
  riskTolerance?: "conservative" | "balanced" | "stretch";
  primaryMotivation?: PrimaryMotivation;
  preferredRunGoalType?: RunGoalType;
  constraints?: Record<string, unknown>;
}

export interface SubmitReadinessInput {
  date?: string;
  energy?: number;
  soreness?: number;
  sleepQuality?: number;
  stress?: number;
  motivation?: number;
  illnessOrPain?: boolean;
  notes?: string | null;
}

export interface CompleteWorkoutInput {
  manualAction?: "link" | "complete" | "undo";
  performedWorkoutReference?: import("./workoutIssuance.js").PerformedWorkoutReference;
  workoutEditId?: string | null;
  workoutRevision?: string | null;
  activityId?: string | null;
  completedAt?: string;
  durationSeconds?: number | null;
  distanceMeters?: number | null;
  targetCalories?: number | null;
  energyKilocalories?: number | null;
  avgPace?: number | null;
  avgHeartRate?: number | null;
  avgPower?: number | null;
  perceivedEffort?: number | null;
  completionQuality?: string;
  notes?: string | null;
}

export interface RebuildPlanInput {
  reason?: PlanningEventType;
}

export interface ActivityForPlanning {
  id: string;
  type: string;
  startedAt: Date;
  durationSecs: number | null;
  distanceM: number | null;
  avgPace: number | null;
  avgHeartRate: number | null;
  sessionEffortRating?: number | null;
  sessionEffortProvenance?: "activity_report" | "linked_completion_report" | null;
}

export interface ReadinessForPlanning {
  date: Date;
  energy: number;
  soreness: number;
  sleepQuality: number;
  stress: number;
  motivation: number;
  illnessOrPain: boolean;
}

export interface PlannedWorkoutForState {
  prescription?: unknown;
  id: string;
  scheduledDate: Date;
  modality: string;
  stimulus: string;
  durationSeconds: number;
  distanceMeters: number | null;
  targetCalories: number | null;
  isKeyWorkout: boolean;
  status: string;
}

export interface AthleteTrainingStateSnapshot {
  asOfDate: Date;
  overallLoadScore: number;
  weeklyMinutes: number;
  weeklyDistanceMeters: number;
  fourWeekAvgMinutes: number;
  fourWeekAvgDistanceMeters: number;
  recentRunSessions3Days: number;
  recentRunSessions7Days: number;
  recentRunDistance7DaysMeters: number;
  consecutiveActiveDays: number;
  longestRecentSessionSeconds: number;
  adherenceRate: number;
  consistencyScore: number;
  fatigueRisk: "low" | "medium" | "high";
  lastHardWorkoutAt: Date | null;
  modalityBreakdown: Record<string, unknown>;
}

export interface WorkoutStepTarget extends Record<string, unknown> {
  /** Inclusive effort bounds; a fixed effort uses [value, value]. */
  rpe?: number[] | null;
}

export interface WorkoutStepDraft {
  label: string;
  kind: string;
  durationSeconds?: number | null;
  distanceMeters?: number | null;
  target?: WorkoutStepTarget | null;
  detail?: string | null;
}

export interface WorkoutBlockDraft {
  blockType: string;
  modality: Modality;
  stimulus: TrainingStimulus;
  durationSeconds?: number | null;
  distanceMeters?: number | null;
  repeats?: number | null;
  restSeconds?: number | null;
  metadata?: Record<string, unknown>;
  steps: WorkoutStepDraft[];
}

export interface PlannedWorkoutDraft {
  scheduledDate: Date;
  modality: Modality;
  stimulus: TrainingStimulus;
  title: string;
  durationSeconds: number;
  distanceMeters?: number | null;
  targetCalories?: number | null;
  intensityModel: string;
  intensityTarget?: Record<string, unknown> | null;
  prescription: Record<string, unknown>;
  isKeyWorkout: boolean;
  blocks: WorkoutBlockDraft[];
}

export interface TrainingStressEstimate {
  score: number;
  hard: boolean;
}

export interface CompletionEvaluationInput {
  workout: PlannedWorkoutForState;
  completion: CompleteWorkoutInput;
}

export type CompletionQuality = "completed" | "partial" | "tooHard" | "feltEasy" | "differentWorkout";

export interface StimulusRequest {
  modality: Modality;
  stimulus: TrainingStimulus;
}

export interface WorkoutGenerationInput {
  scheduledDate: Date;
  modality: Modality;
  stimulus: TrainingStimulus;
  durationMinutes: number;
  allowShortSession?: boolean;
  runWalk?: boolean;
  runWalkStage?: { runSeconds: number; walkSeconds: number; continuousTrial: boolean };
  baselineContext?: string;
  distanceMeters?: number | null;
  targetCalories?: number | null;
  isKeyWorkout?: boolean;
  athleteState: AthleteTrainingStateSnapshot;
}

export interface ProgressionInput {
  athleteState: AthleteTrainingStateSnapshot;
  previousWorkout?: PlannedWorkoutForState;
}

export interface ModalityProgression {
  durationMinutes: number;
}

export interface ModalityAdapter {
  modality: Modality;
  canSatisfy(input: StimulusRequest): boolean;
  generateWorkout(input: WorkoutGenerationInput): PlannedWorkoutDraft;
  estimateStress(workout: PlannedWorkoutDraft): TrainingStressEstimate;
  evaluateCompletion(input: CompletionEvaluationInput): CompletionQuality;
  progress(input: ProgressionInput): ModalityProgression;
}

export interface PlanGenerationResult {
  summary: string;
  phase: TrainingPlanPhase;
  workouts: PlannedWorkoutDraft[];
  engineDecision: Record<string, unknown>;
}

export interface PlanningEventResult {
  eventId: string;
  status: "completed" | "ignored" | "failed";
  createdVersionId?: string;
  message: string;
}

export interface PlanningState {
  /** Serialized planning observation watermark, not a count of source mutations. */
  revision: number;
  calendar: import("../accountCalendar.js").PlanningCalendarContext;
  runningPlanReview?: import("./runningPlanReview.js").RunningPlanReview | null;
  editContext?: WorkoutEditContext | null;
  roadmap?: unknown | null;
  goal: unknown | null;
  plan: unknown | null;
  currentVersion: unknown | null;
  today: unknown | null;
  workouts: unknown[];
  upcoming: unknown[];
  recommendations: TrainingPlanRecommendation[];
  athleteState: unknown | null;
  latestAdjustment: unknown | null;
  planningStatus: PlanningStatus;
}

export interface TodayPlanningResponse {
  runningPlanReview?: import("./runningPlanReview.js").RunningPlanReview | null;
  workout: unknown | null;
  adjustment: unknown | null;
  guideLine: string;
  planningStatus: PlanningStatus;
}

export interface PlanRecommendationsResponse {
  recommendations: TrainingPlanRecommendation[];
  source: "server";
  generatedAt: string;
  activePlanId?: string | null;
  catalogVersion: string;
}

export type ActivitySuggestionStatus = "suggested" | "restRecommended" | "noSuggestion";

export type ActivitySuggestionSource = "plan" | "adaptive" | "recovery" | "offlineCache";

export type ActivitySuggestionRelationship =
  | "todayPlannedWorkout"
  | "adjustedFromPlan"
  | "planFallback"
  | "noPlanSuggestion"
  | "optionalRecovery"
  | "rest";

export type ActivitySuggestionIntensityModel = "rpe" | "pace" | "heartRate" | "power" | "open";

export interface ActivitySuggestion {
  id: string;
  title: string;
  modality: Modality;
  stimulus: TrainingStimulus;
  durationMinutes: number;
  allowShortSession?: boolean;
  runWalk?: boolean;
  distanceMeters?: number | null;
  targetCalories?: number | null;
  effortLabel: string;
  intensityModel: ActivitySuggestionIntensityModel;
  intensityTarget?: Record<string, unknown> | null;
  why: string;
  steps: string[];
  startLabel: string;
  plannedWorkoutId?: string | null;
  archetypeId?: string | null;
  catalogWorkout?: import("../../data/standaloneWorkouts.js").StandaloneWorkoutCatalogItem;
  effectiveWorkout?: import("../../data/standaloneWorkouts.js").StandaloneWorkoutCatalogItem;
  catalogVersion?: number;
  workoutEditId?: string;
  workoutRevision?: string;
  performedWorkoutReference?: import("./workoutIssuance.js").PerformedWorkoutReference;
  durationSeconds?: number;
  optional: boolean;
}

export interface ActivitySuggestionPlanContext {
  planId: string;
  planVersionId?: string | null;
  title?: string | null;
}

export interface WorkoutEditContext {
  baseRevision: string;
  canEditTarget: boolean;
  canEditEffort: boolean;
  canConvertGoal: boolean;
  limitation: "structuredWorkout" | "unsupportedTargets" | null;
  minimumDurationSeconds: number;
  maximumDurationSeconds: number;
  minimumDistanceMeters: number;
  maximumDistanceMeters: number;
  effortPresets: Array<{ id: string; min: number; max: number }>;
  currentEffortPreset: string | null;
}

export interface ActivitySuggestionResponse {
  runningPlanReview?: import("./runningPlanReview.js").RunningPlanReview | null;
  workoutEditOperation?: string;
  editContext?: WorkoutEditContext | null;
  status: ActivitySuggestionStatus;
  source: ActivitySuggestionSource;
  relationship: ActivitySuggestionRelationship;
  primary: ActivitySuggestion | null;
  alternates: ActivitySuggestion[];
  guideLine: string;
  planningStatus: PlanningStatus;
  generatedAt: string;
  validForDate: string;
  validUntil: string;
  planVersionId?: string | null;
  planContext?: ActivitySuggestionPlanContext | null;
  activityWatermark: {
    lastActivityId?: string | null;
    lastActivityStartedAt?: string | null;
  };
  decision: {
    algorithmVersion: string;
    reasons: string[];
    safetyFlags: string[];
  };
}
