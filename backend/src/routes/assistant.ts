import { legacyAssistantConversationKey } from "../services/companion/activitySignalPrivacy.js";
import { assistantInterpretRequestSchema, interpretAssistant } from "../services/assistantInterpretation.js";
import { Hono } from "hono";
import { z } from "zod";
import { zValidator } from "@hono/zod-validator";
import { generateAssistantReply } from "../services/ai.js";
import { getAuthenticatedAppUser, getAuthenticatedIdentity } from "../services/currentUser.js";
import { getPrismaClient } from "../services/prisma.js";
import { runAssistantActivityTools } from "../services/assistantActivityTools.js";
import type { AppEnv } from "../types/hono.js";
import { runCompanionTurn } from "../services/companion/companionOrchestrator.js";

import { aiEligibleActivityWhere } from "../services/aiActivityPrivacy.js";
import { relativeDayWindow, zonedDateParts, safeTimeZoneIdentifier } from "../services/assistantActivityTools.js";
const router = new Hono<AppEnv>();

const assistantCapabilitySchema = z.enum([
  "discover",
  "navigate",
  "support",
  "brainstorm",
  "plan",
]);

const assistantMessageSchema = z.object({
  role: z.enum(["user", "assistant"]),
  text: z.string().min(1),
  capability: assistantCapabilitySchema.optional(),
});

const assistantContextSchema = z.object({
  guideName: z.string(),
  activityCount: z.number().int().nonnegative(),
  weeklyDistanceKilometers: z.number().nonnegative(),
  currentGoalSummary: z.string().optional().nullable(),
  currentScreen: z.string().optional().nullable(),
  isRecordingActive: z.boolean().optional().default(false),
  timeZoneIdentifier: z.string().optional().nullable(),
});

router.post("/interpret", zValidator("json", assistantInterpretRequestSchema), async (c) => {
  if (!getAuthenticatedIdentity(c)) return c.json({ error: "Authentication required" }, 401);
  try {
    return c.json(await interpretAssistant(c.req.valid("json"), c.get("locale")));
  } catch (error) {
    // Provider error messages may contain input/output: log only a safe error class.
    console.warn("Assistant interpretation failed", { operation: "assistant_interpret", errorType: error instanceof Error ? error.name : "unknown" });
    return c.json({ error: "Assistant interpretation unavailable" }, 503);
  }
});

router.post(
  "/chat",
  zValidator(
    "json",
    z.object({
      prompt: z.string().min(1),
      capability: assistantCapabilitySchema,
      context: assistantContextSchema,
      messages: z.array(assistantMessageSchema).max(16).default([]),
    })
  ),
  async (c) => {
    const body = c.req.valid("json");
    const auth = getAuthenticatedIdentity(c);
    if (process.env.DATABASE_URL && auth) {
      const user = await getAuthenticatedAppUser(c).catch(() => null);
      if (user) {
        const task = body.context.isRecordingActive
          ? "live_guidance"
          : body.capability === "plan"
            ? "prepare_week"
            : body.capability === "support" || body.capability === "navigate" || body.capability === "discover"
              ? "product_help"
              : "answer_training_question";
        const companion = await runCompanionTurn(getPrismaClient(), user.id, {
          task,
          surface: body.context.isRecordingActive ? "live_session" : "assistant",
          prompt: body.prompt,
          conversationKey: legacyAssistantConversationKey(c.req.header("X-Plainstride-Garmin-Capability")),
          recentMessages: body.messages.map((message) => ({ role: message.role, text: message.text })),
          currentEntityIds: [],
          clientCapabilities: ["legacy-message"],
          isOffline: false,
          timeZoneIdentifier: body.context.timeZoneIdentifier,
          signals: [],
        }, c.get("locale")).catch((error) => {
          console.error("Companion adapter failed", error);
          return null;
        });
        if (companion) return c.json({ message: companion.message, locale: companion.locale });
      }
    }
    const activityTools =
      process.env.DATABASE_URL && auth
        ? await (async () => {
            const user = await getAuthenticatedAppUser(c);
            if (!user) return null;
            return runAssistantActivityTools({
              prisma: getPrismaClient(),
              userId: user.id,
              prompt: body.prompt,
              timeZoneIdentifier: body.context.timeZoneIdentifier,
            });
          })().catch((error) => {
            console.error("Assistant activity tools failed", error);
            return null;
          })
        : null;

    if (activityTools?.directAnswer) {
      return c.json({ message: activityTools.directAnswer });
    }

    // Client history is a page cache and cannot supply complete account totals.
    let authoritativeContext: Omit<typeof body.context, "activityCount" | "weeklyDistanceKilometers"> & { activityCount: number | null; weeklyDistanceKilometers: number | null } = body.context;
    if (process.env.DATABASE_URL && auth) {
      const user = await getAuthenticatedAppUser(c);
      if (user) {
        try {
          const now = new Date();
          const timeZone = safeTimeZoneIdentifier(body.context.timeZoneIdentifier);
          const date = zonedDateParts(now, timeZone);
          const weekday = new Date(Date.UTC(date.year, date.month - 1, date.day)).getUTCDay();
          const weekStart = relativeDayWindow(now, -((weekday + 6) % 7), timeZone).start;
          const [lifetime, week] = await Promise.all([
            getPrismaClient().activity.aggregate({ where: { userId: user.id, deletedAt: null, AND: aiEligibleActivityWhere() }, _count: true }),
            getPrismaClient().activity.aggregate({ where: { userId: user.id, deletedAt: null, startedAt: { gte: weekStart, lte: now }, AND: aiEligibleActivityWhere() }, _sum: { distanceM: true } }),
          ]);
          authoritativeContext = { ...body.context, activityCount: lifetime._count, weeklyDistanceKilometers: (week._sum.distanceM ?? 0) / 1_000 };
        } catch (error) {
          console.error("[statistics] assistant_snapshot_failed", { category: error instanceof Error ? error.name : "unknown" });
          authoritativeContext = { ...body.context, activityCount: null, weeklyDistanceKilometers: null };
        }
      }
    }
    const reply = await generateAssistantReply({
      prompt: body.prompt,
      capability: body.capability,
      context: authoritativeContext,
      messages: body.messages,
      firebaseUid: auth?.internalUserId ?? auth?.providerSubject ?? undefined,
      activityContext: activityTools?.context,
      locale: c.get("locale"),
    });
    return c.json({ message: reply, locale: c.get("locale") });
  }
);

export default router;
