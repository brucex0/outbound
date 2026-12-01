import { roomAccess, transaction, VoiceDenied } from "../services/liveVoiceAuthorization.js";
import { Hono } from "hono";
import { z } from "zod";
import { zValidator } from "@hono/zod-validator";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { getPrismaClient } from "../services/prisma.js";
import { requireDatabase } from "../services/database.js";
import { ablyChannel, issueAblyToken } from "../services/ably.js";
import { eligibleActivityEvent } from "../services/activityEventParticipation.js";
import { activityEventCapabilities } from "../services/activityEvents.js";
import { Prisma } from "@prisma/client";
import type { AppEnv } from "../types/hono.js";

const router = new Hono<AppEnv>();
const tokenSchema = z.object({
  kind: z.enum(["group_run", "live_share", "voice_room"]),
  sessionId: z.string().min(1).max(128),
});

router.post("/token", zValidator("json", tokenSchema), async (c) => {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication is required." }, 401);
  const { kind, sessionId } = c.req.valid("json");
  const prisma = getPrismaClient();
  let capabilities: string[] | null = null;

  if (kind === "voice_room") {
    try { await transaction(db => roomAccess(db, sessionId, user.id)); capabilities = ["subscribe"]; }
    catch (error) { if (!(error instanceof VoiceDenied)) console.error("voice_realtime_access", { category: "authorization_unavailable" }); }
  } else if (kind === "group_run") {
    const participant = await prisma.liveGroupParticipant.findUnique({
      where: { sessionId_userId: { sessionId, userId: user.id } },
      include: { session: { include: { activityEvent: true } } },
    });
    const event = participant ? await eligibleActivityEvent(user.id, participant.session.activityEventId) : null;
    if (participant && !event) {
      await prisma.liveGroupParticipant.updateMany({ where: { sessionId, userId: user.id }, data: {
        status: "left", leftAt: new Date(), lastLocationAt: null, lastLocation: Prisma.DbNull, lastActivitySnapshot: Prisma.DbNull,
      } });
      console.info("group_realtime_access", { result: "revoked", reason: "event_ineligible", status: 404 });
    }
    if (event && activityEventCapabilities(event, user.id).mapJoin && participant?.session.status === "active" && participant.session.expiresAt > new Date()
      && participant.status === "active") {
      capabilities = ["publish", "subscribe"];
    }
  } else {
    const share = await prisma.safetyLiveShare.findFirst({
      where: {
        id: sessionId,
        status: "active",
        expiresAt: { gt: new Date() },
        OR: [
          { userId: user.id },
          { recipients: { some: { recipientId: user.id } } },
        ],
      },
      select: { userId: true },
    });
    if (share) capabilities = share.userId === user.id ? ["publish", "subscribe"] : ["subscribe"];
  }

  if (!capabilities) return c.json({ error: "Live session not found." }, 404);
  try {
    const channel = ablyChannel(kind, sessionId);
    const token = await issueAblyToken({ channel, clientId: user.id, capabilities });
    return c.json({ token: token.token, expiresAt: token.expires, channel, clientId: user.id });
  } catch {
    return c.json({ error: "Realtime connection is unavailable." }, 503);
  }
});

export default router;
