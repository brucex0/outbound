import { bodyLimit } from "hono/body-limit";
import { activityEventRouteSchema, activityEventRouteUpdate, eventRouteVisible, supportsActivityEventRoute } from "../services/activityEventRoute.js";
import { isIndoorActivity, newSocialIndoorArea, socialIndoorPresentation } from "../services/socialIndoorArea.js";
import { Hono, type Context } from "hono";
import { Prisma } from "@prisma/client";
import { z } from "zod";
import { zValidator } from "@hono/zod-validator";
import { requireDatabase } from "../services/database.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { getPrismaClient } from "../services/prisma.js";
import type { AppEnv } from "../types/hono.js";
import { deliverPushNotification } from "../services/pushNotifications.js";
import {
  activityRecognitionKey,
  activityRecognitionsForActivities,
  type ActivityRecognitionPayload,
  awardRecognition,
  evaluateGoodTeammate,
  recognitionAwards,
} from "../services/recognition.js";
import { assertGroupMember } from "../services/groups.js";
import { activitySplits } from "../services/activitySplits.js";
import { decodeStoredActivityRoute } from "../services/activityRouteCodec.js";
import { socialFeedPhotoMetadata } from "../services/socialFeedPhotoMetadata.js";
import { protectSocialRoute, socialRoutePrivacyPolicy } from "../services/socialRoutePrivacy.js";
import { compactPerson } from "../services/apiAssetURLs.js";
import {
  claimReferral,
  ensurePersonalReferralCode,
  isPersonalReferralCode,
  normalizePersonalReferralCode,
  RewardCodeError,
} from "../services/entitlements.js";

import { existingOpenRoomInvitation, activityEventCapabilities, activityEventInvitationReview, closeExpiredAdhocEvents, eligibleEventInvitation, hasActivityEventParticipantView, leaveActivityEvent, ensureAdhocActivityEvent, createActivityEvent, createEventInvitation, acceptEventInvitation, closeActivityEvent } from "../services/activityEvents.js";
import { eligibleActivityEvent, startEventParticipation } from "../services/activityEventParticipation.js";
import { attendingStatuses, changeEventAttendance, rsvpIsOpen, saveEventAttendance } from "../services/activityEventAttendance.js";

import { guestCaptainProjection } from "../services/weeklyRunGuests.js";
import { activityDogSelect, activityDogSnapshots } from "../services/activityDogs.js";
import { recurrenceSchema, occurrenceScopeSchema, createActivitySeries, ensureGroupActivityOccurrences, updateActivitySeries, cancelActivitySeries, SeriesError } from "../services/groupActivitySeries.js";

const router = new Hono<AppEnv>();
const activityEventReconciliationWindowMs = 4 * 60 * 60 * 1000;
const socialFeedPageSize = 12;
const socialRoutePreviewMaxPoints = 120;
const socialConnectionsPageSize = 20;
const socialPeopleSearchLimit = 20;
const workoutPresenceTTLms = 3 * 60 * 1000;
const reactionSchema = z.object({ type: z.enum(["fire", "clap", "heart", "strong"]) });
const commentSchema = z.object({ body: z.string().trim().min(1).max(500) });
const reportSchema = z.object({
  targetType: z.enum(["post", "comment", "user"]),
  targetId: z.string().min(1),
  reason: z.enum(["spam", "harassment", "hate", "sexual", "violence", "privacy", "other"]),
  details: z.string().trim().max(500).optional(),
});
const createActivityEventSchema = z.object({
  title: z.string().trim().min(1).max(80),
  activityType: z.enum(["running", "cycling", "hiking", "walking", "swimming", "strength", "mobility"]).default("running"),
  startsAt: z.string().datetime(),
  durationMinutes: z.number().int().min(15).max(24 * 60).default(60),
  locationName: z.string().trim().max(120).nullable().optional(),
  latitude: z.number().finite().min(-90).max(90).nullable().optional(),
  longitude: z.number().finite().min(-180).max(180).nullable().optional(),
  note: z.string().trim().max(240).nullable().optional(),
  route: activityEventRouteSchema.nullable().optional(),
  groupId: z.string().min(1).nullable().optional(),
  participationMode: z.enum(["hybrid", "in_person"]).default("hybrid"),
  recurrence: recurrenceSchema.nullable().optional(),
  idempotencyKey: z.string().min(8).max(128).optional(),
}).superRefine((value, context) => {
  if ((value.latitude == null) !== (value.longitude == null)) {
    context.addIssue({
      code: z.ZodIssueCode.custom,
      message: "Latitude and longitude must be provided together.",
      path: [value.latitude == null ? "latitude" : "longitude"],
    });
  }
});
const invitationBatchSchema = z.object({ recipientUserIds: z.array(z.string().min(1)).min(1).max(50) });
const updateActivityEventSchema = z.object({
  title: z.string().trim().min(1).max(80).optional(),
  activityType: z.enum(["running", "cycling", "hiking", "walking", "swimming", "strength", "mobility"]).optional(),
  startsAt: z.string().datetime().optional(),
  durationMinutes: z.number().int().min(15).max(24 * 60).optional(),
  locationName: z.string().trim().max(120).nullable().optional(),
  latitude: z.number().finite().min(-90).max(90).nullable().optional(),
  longitude: z.number().finite().min(-180).max(180).nullable().optional(),
  note: z.string().trim().max(240).nullable().optional(),
  route: activityEventRouteSchema.nullable().optional(),
  participationMode: z.enum(["hybrid", "in_person"]).optional(),
  recurrence: recurrenceSchema.nullable().optional(),
  scope: occurrenceScopeSchema.default("this"),
  stopRepeating: z.boolean().default(false),
}).superRefine((value, context) => {
  if ((value.latitude == null) !== (value.longitude == null) && (value.latitude !== undefined || value.longitude !== undefined)) {
    context.addIssue({
      code: z.ZodIssueCode.custom,
      message: "Latitude and longitude must be provided together.",
      path: [value.latitude == null ? "latitude" : "longitude"],
    });
  }
});
const linkActivityEventSchema = z.object({ activityId: z.string().min(1) });
const attendanceModeSchema = z.object({ attendanceMode: z.enum(["in_person", "virtual"]) });
const workoutPresenceSchema = z.object({ clientSessionId: z.string().uuid() }).strict();

router.get("/home", socialHome);
router.get("/together", socialHome);

router.put("/workout-presence", zValidator("json", workoutPresenceSchema), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const { clientSessionId } = c.req.valid("json");
  await getPrismaClient().activeWorkoutPresence.upsert({
    where: { userId: user.id },
    create: {
      userId: user.id,
      clientSessionId,
      expiresAt: new Date(Date.now() + workoutPresenceTTLms),
    },
    update: {
      clientSessionId,
      expiresAt: new Date(Date.now() + workoutPresenceTTLms),
    },
  });
  return c.json({ ok: true });
});

router.delete("/workout-presence/:clientSessionId", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const parsedID = z.string().uuid().safeParse(c.req.param("clientSessionId"));
  if (!parsedID.success) return c.json({ error: "Invalid workout session ID." }, 400);
  await getPrismaClient().activeWorkoutPresence.deleteMany({
    where: { userId: user.id, clientSessionId: parsedID.data },
  });
  return c.json({ ok: true });
});

async function socialHome(c: Context<AppEnv>) {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const prisma = getPrismaClient();
  const audience = await socialAudience(user.id);
  const { connections } = audience;
  await ensureGroupActivityOccurrences(user.id);
  await refreshActivityEventStatuses();
  const unsharedActivities = await prisma.activity.findMany({
    where: { userId: user.id, deletedAt: null, posts: { none: {} } },
    select: { id: true, createdAt: true },
  });
  if (unsharedActivities.length > 0) {
    await prisma.post.createMany({
      data: unsharedActivities.map((activity) => ({
        userId: user.id,
        activityId: activity.id,
        visibility: "connections",
        createdAt: activity.createdAt,
      })),
      skipDuplicates: true,
    });
  }
  const visibility = [
    { creatorId: user.id },
    { creatorId: { in: [user.id, ...connections] }, visibility: "connections" },
    { participants: { some: { userId: user.id, status: "going" } } },
    { invitations: { some: { recipientId: user.id, status: { in: ["pending", "accepted", "cancelled"] } } } },
    { group: { members: { some: { userId: user.id, status: "active" } } } },
  ];
  // Personal activity lists require current Group membership even when a
  // connection, previous RSVP, or invitation independently grants visibility.
  const groupMembership = {
    OR: [
      { groupId: null },
      { group: { members: { some: { userId: user.id, status: "active" } } } },
    ],
  };
  const feedCursorValue = c.req.query("feedCursor");
  const feedCursor = feedCursorValue ? decodeFeedCursor(feedCursorValue) : null;
  if (feedCursorValue && !feedCursor) return c.json({ error: "Invalid activity feed cursor." }, 400);
  const [upcomingRuns, pastEvents, memberships, posts, invitations] = await Promise.all([
    prisma.activityEvent.findMany({
      where: {
        status: { in: ["scheduled", "active"] },
        OR: visibility,
        AND: [groupMembership],
      },
      include: activityEventInclude(user.id),
      orderBy: { startsAt: "asc" },
      take: 5,
    }),
    prisma.activityEvent.findMany({
      where: {
        status: { in: ["reconciling", "completed", "cancelled"] },
        OR: visibility,
        AND: [groupMembership],
      },
      include: activityEventInclude(user.id),
      orderBy: { startsAt: "desc" },
      take: 10,
    }),
    prisma.groupMember.findMany({ where: { userId: user.id, status: "active" }, include: { group: true } }),
    socialPostsPage(user.id, connections, feedCursor),
    prisma.invitation.findMany({
      where: { recipientId: user.id, status: "pending", expiresAt: { gt: new Date() }, activityEventId: { not: null } },
      include: { sender: { select: socialPersonSelect }, activityEvent: { select: { id: true, title: true } } },
      orderBy: { createdAt: "desc" },
      take: 50,
    }),
  ]);

  return c.json({
    upcomingRuns: upcomingRuns.map((activity) => activityEventPayload(activity, user.id, audience)),
    pastEvents: pastEvents.map((activity) => activityEventPayload(activity, user.id, audience)),
    groups: memberships.map((membership) => ({ ...membership.group, role: membership.role })),
    posts: posts.posts,
    invitations: invitations.map((invitation) => ({ id: invitation.id, kind: "activityEvent", title: invitation.activityEvent?.title ?? "Activity invitation", sender: compactPerson(invitation.sender), objectId: invitation.activityEventId })),
    nextFeedCursor: posts.nextFeedCursor,
  });
}

router.get("/posts", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const connections = await acceptedConnectionIDs(user.id);
  const personId = c.req.query("userId");
  if (personId !== undefined && personId !== user.id && !connections.includes(personId)) {
    console.warn("[social] posts rejected reason=not_connected status=404");
    return c.json({ error: "Profile not found." }, 404);
  }
  const cursorValue = c.req.query("cursor");
  const cursor = cursorValue ? decodeFeedCursor(cursorValue) : null;
  if (cursorValue && !cursor) {
    console.warn("[social] posts rejected reason=invalid_cursor status=400");
    return c.json({ error: "Invalid activity feed cursor." }, 400);
  }
  return c.json(await socialPostsPage(user.id, connections, cursor, personId));
});

async function socialPostsPage(
  viewerId: string,
  connections: string[],
  feedCursor: ReturnType<typeof decodeFeedCursor>,
  personId?: string,
) {
  const prisma = getPrismaClient();
  const posts = await prisma.post.findMany({
    where: {
      userId: personId ?? { in: [viewerId, ...connections] },
      activityId: { not: null },
      activity: { deletedAt: null },
      visibility: { in: ["connections", "public"] },
      deletedAt: null,
      ...(feedCursor ? {
        OR: [
          { activity: { startedAt: { lt: feedCursor.createdAt } } },
          { activity: { startedAt: feedCursor.createdAt }, id: { lt: feedCursor.id } },
        ],
      } : {}),
    },
    include: {
      user: { select: socialPersonSelect },
      activity: { select: socialPostActivitySelect },
      reactions: { select: { id: true, userId: true, type: true, user: { select: socialPersonSelect } }, orderBy: { createdAt: "asc" as const } },
      comments: {
        include: { author: { select: socialPersonSelect } },
        orderBy: { createdAt: "asc" },
        take: 2,
      },
      _count: { select: { comments: true } },
    },
    orderBy: [{ activity: { startedAt: "desc" } }, { id: "desc" }],
    take: socialFeedPageSize + 1,
  });
  const feedPosts = posts.slice(0, socialFeedPageSize);
  const lastFeedPost = feedPosts.at(-1);
  const lastFeedTimestamp = lastFeedPost?.activity?.startedAt;
  const nextFeedCursor = posts.length > socialFeedPageSize && lastFeedPost
    && lastFeedTimestamp
    ? encodeFeedCursor(lastFeedTimestamp, lastFeedPost.id)
    : null;
  const activityRecognitionSources = feedPosts.flatMap((post) => (
    post.activity?.clientActivityId
      ? [{ userId: post.userId, clientActivityId: post.activity.clientActivityId }]
      : []
  ));
  const activityRecognitions = await activityRecognitionsForActivities(activityRecognitionSources, viewerId);

  return {
    posts: await Promise.all(feedPosts.map((post) => postPayload(
      post,
      viewerId,
      activityRecognitions.get(post.activity?.clientActivityId
        ? activityRecognitionKey(post.userId, post.activity.clientActivityId)
        : "") ?? [],
    ))),
    nextFeedCursor,
  };
}

function encodeFeedCursor(createdAt: Date, id: string) {
  return Buffer.from(JSON.stringify({ createdAt: createdAt.toISOString(), id }), "utf8").toString("base64url");
}

function decodeFeedCursor(value: string): { createdAt: Date; id: string } | null {
  try {
    const decoded = JSON.parse(Buffer.from(value, "base64url").toString("utf8")) as {
      createdAt?: unknown;
      id?: unknown;
    };
    if (typeof decoded.createdAt !== "string" || typeof decoded.id !== "string" || !decoded.id) return null;
    const createdAt = new Date(decoded.createdAt);
    return Number.isNaN(createdAt.getTime()) ? null : { createdAt, id: decoded.id };
  } catch {
    return null;
  }
}

router.get("/connections", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const cursorValue = c.req.query("cursor");
  const cursor = cursorValue ? decodeFeedCursor(cursorValue) : null;
  if (cursorValue && !cursor) return c.json({ error: "Invalid connections cursor." }, 400);
  const connections = await getPrismaClient().connection.findMany({
    where: {
      AND: [
        { OR: [{ requesterId: user.id }, { addresseeId: user.id }] },
        ...(cursor ? [{
          OR: [
            { updatedAt: { lt: cursor.createdAt } },
            { updatedAt: cursor.createdAt, id: { lt: cursor.id } },
          ],
        }] : []),
      ],
    },
    include: {
      requester: { select: socialPersonSelect },
      addressee: { select: socialPersonSelect },
    },
    orderBy: [{ updatedAt: "desc" }, { id: "desc" }],
    take: socialConnectionsPageSize + 1,
  });
  const page = connections.slice(0, socialConnectionsPageSize);
  const now = new Date();
  const acceptedPersonIDs = page
    .filter((connection) => connection.status === "accepted")
    .map((connection) => connection.requesterId === user.id ? connection.addresseeId : connection.requesterId);
  const activeWorkoutPresences = acceptedPersonIDs.length > 0
    ? await getPrismaClient().activeWorkoutPresence.findMany({
        where: {
          userId: { in: acceptedPersonIDs },
          expiresAt: { gt: now },
        },
        select: { userId: true },
      })
    : [];
  const activeUserIDs = new Set(activeWorkoutPresences.map((presence) => presence.userId));
  const lastConnection = page.at(-1);
  const nextCursor = connections.length > socialConnectionsPageSize && lastConnection
    ? encodeFeedCursor(lastConnection.updatedAt, lastConnection.id)
    : null;
  return c.json({
    connections: page.map((connection) => connectionPayload(connection, user.id, activeUserIDs)),
    nextCursor,
  });
});

router.get("/people/search", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const query = c.req.query("q")?.trim().normalize("NFKC").slice(0, 50);
  if (!query) return c.json({ people: [], matchMode: "none" });
  const blocked = await blockedUserIDs(user.id);
  const excludedUserIDs = [user.id, ...blocked];
  let people: SocialPeopleSearchRow[];
  if (Array.from(query).length < 3) {
    people = await literalPeopleSearch(query, excludedUserIDs);
  } else {
    try {
      people = await fuzzyPeopleSearch(query, excludedUserIDs);
    } catch (error) {
      if (!isMissingTrigramExtension(error)) throw error;
      people = await literalPeopleSearch(query, excludedUserIDs);
    }
  }
  const relationships = await getPrismaClient().connection.findMany({
    where: {
      OR: [
        { requesterId: user.id, addresseeId: { in: people.map((person) => person.id) } },
        { addresseeId: user.id, requesterId: { in: people.map((person) => person.id) } },
      ],
    },
  });
  const matchKinds = new Set(people.map((person) => person.matchKind));
  const matchMode = matchKinds.size === 0
    ? "none"
    : matchKinds.size === 1
      ? people[0].matchKind
      : "mixed";
  return c.json({
    people: people.map((person) => {
      const relationship = relationships.find((candidate) =>
        candidate.requesterId === person.id || candidate.addresseeId === person.id
      );
      return {
        id: person.id,
        username: person.username,
        displayName: person.displayName,
        avatarUrl: compactPerson(person).avatarUrl,
        relationship: relationship
          ? {
              id: relationship.id,
              status: relationship.status,
              direction: relationship.requesterId === user.id ? "outgoing" : "incoming",
            }
          : null,
      };
    }),
    matchMode,
  });
});

type SocialPeopleSearchRow = {
  id: string;
  username: string;
  displayName: string;
  avatarUrl: string | null;
  matchKind: "literal" | "fuzzy";
};

async function literalPeopleSearch(query: string, excludedUserIDs: string[]): Promise<SocialPeopleSearchRow[]> {
  const people = await getPrismaClient().user.findMany({
    where: {
      id: { notIn: excludedUserIDs },
      OR: [
        { displayName: { contains: query, mode: "insensitive" } },
        { username: { contains: query, mode: "insensitive" } },
      ],
    },
    select: socialPersonSelect,
    orderBy: [{ displayName: "asc" }, { username: "asc" }],
    take: socialPeopleSearchLimit,
  });
  return people.map((person) => ({ ...person, matchKind: "literal" }));
}

async function fuzzyPeopleSearch(query: string, excludedUserIDs: string[]): Promise<SocialPeopleSearchRow[]> {
  return getPrismaClient().$transaction(async (transaction) => {
    await transaction.$executeRaw`SET LOCAL pg_trgm.similarity_threshold = 0.35`;
    await transaction.$executeRaw`SET LOCAL pg_trgm.strict_word_similarity_threshold = 0.35`;
    return transaction.$queryRaw<SocialPeopleSearchRow[]>(Prisma.sql`
      SELECT
        candidate.id,
        candidate.username,
        candidate."displayName",
        candidate."avatarUrl",
        CASE
          WHEN strpos(lower(candidate."displayName"), lower(${query})) > 0
            OR strpos(lower(candidate.username), lower(${query})) > 0
          THEN 'literal'
          ELSE 'fuzzy'
        END AS "matchKind"
      FROM "User" AS candidate
      WHERE candidate.id NOT IN (${Prisma.join(excludedUserIDs)})
        AND (
          strpos(lower(candidate."displayName"), lower(${query})) > 0
          OR strpos(lower(candidate.username), lower(${query})) > 0
          OR ${query} <<% candidate."displayName"
          OR candidate.username % ${query}
        )
      ORDER BY
        CASE
          WHEN lower(candidate.username) = lower(${query}) THEN 0
          WHEN lower(candidate."displayName") = lower(${query}) THEN 1
          WHEN strpos(lower(candidate.username), lower(${query})) = 1 THEN 2
          WHEN strpos(lower(candidate."displayName"), lower(${query})) = 1
            OR strpos(lower(candidate."displayName"), ' ' || lower(${query})) > 0 THEN 3
          WHEN strpos(lower(candidate.username), lower(${query})) > 0
            OR strpos(lower(candidate."displayName"), lower(${query})) > 0 THEN 4
          ELSE 5
        END,
        GREATEST(
          similarity(candidate.username, ${query}),
          strict_word_similarity(${query}, candidate."displayName")
        ) DESC,
        candidate."displayName" ASC,
        candidate.username ASC
      LIMIT ${socialPeopleSearchLimit}
    `);
  });
}

function isMissingTrigramExtension(error: unknown): boolean {
  return error instanceof Prisma.PrismaClientKnownRequestError
    && error.code === "P2010"
    && error.meta?.code === "42883";
}

router.post("/connections", zValidator("json", z.object({ userId: z.string().min(1) })), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const outcome = await createConnectionRequest(user, c.req.valid("json").userId);
  if (!outcome.ok) return c.json({ error: outcome.error }, outcome.status);
  return c.json(outcome.connection, outcome.created ? 201 : 200);
});

router.post("/connection-links", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const code = await ensurePersonalReferralCode(getPrismaClient(), user.id);
  return c.json({
    code,
    url: `${publicWebBaseURL()}/invite/r/${code}`,
  });
});

router.get("/connection-links/:code", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const code = normalizePersonalReferralCode(c.req.param("code"));
  if (!isPersonalReferralCode(code)) {
    return c.json({ error: "Connection link not found." }, 404);
  }
  const link = await getPrismaClient().referralLink.findUnique({
    where: { code },
    include: { creator: { select: socialPersonSelect } },
  });
  if (!link || (await blockedUserIDs(user.id)).includes(link.creatorId)) {
    return c.json({ error: "Connection link not found." }, 404);
  }
  const isSelf = link.creatorId === user.id;
  const relationship = isSelf ? null : await getPrismaClient().connection.findFirst({
    where: {
      OR: [
        { requesterId: user.id, addresseeId: link.creatorId },
        { requesterId: link.creatorId, addresseeId: user.id },
      ],
    },
  });
  return c.json({
    person: {
      ...compactPerson(link.creator),
      relationship: relationship ? {
        id: relationship.id,
        status: relationship.status,
        direction: relationship.requesterId === user.id ? "outgoing" : "incoming",
      } : null,
    },
    isSelf,
  });
});

router.post("/connection-links/:code/request", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const code = normalizePersonalReferralCode(c.req.param("code"));
  if (!isPersonalReferralCode(code)) {
    return c.json({ error: "Connection link not found." }, 404);
  }
  const link = await getPrismaClient().referralLink.findUnique({
    where: { code },
    include: { creator: { select: socialPersonSelect } },
  });
  if (!link) return c.json({ error: "Connection link not found." }, 404);
  if (link.creatorId === user.id) {
    return c.json({ result: "self", person: compactPerson(link.creator), relationship: null });
  }

  const outcome = await createConnectionRequest(user, link.creatorId);
  if (!outcome.ok) return c.json({ error: "Connection link not found." }, outcome.status);
  try {
    await claimReferral(getPrismaClient(), user.id, code);
  } catch (error) {
    if (!(error instanceof RewardCodeError)) {
      console.error("Plainstride invitation claim failed while connecting; continuing connection request.", error);
    }
  }
  return c.json({
    result: outcome.result,
    person: compactPerson(link.creator),
    relationship: {
      id: outcome.connection.id,
      status: outcome.connection.status,
      direction: outcome.connection.requesterId === user.id ? "outgoing" : "incoming",
    },
  }, outcome.created ? 201 : 200);
});

router.post("/connections/:id/accept", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const result = await getPrismaClient().connection.updateMany({ where: { id: c.req.param("id"), addresseeId: user.id, status: "pending" }, data: { status: "accepted" } });
  if (!result.count) return c.json({ error: "Connection request not found." }, 404);
  const connection = await getPrismaClient().connection.findUnique({ where: { id: c.req.param("id") } });
  if (connection) {
    await dismissSocialNotification(user.id, "connectionRequest", connection.id);
    await createSocialNotification(connection.requesterId, user.id, "connectionAccepted", connection.id, `${user.displayName} accepted your connection request.`);
  }
  return c.json({ ok: true });
});

router.post("/users/:id/block", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const blockedId = c.req.param("id");
  if (blockedId === user.id) return c.json({ error: "You cannot block yourself." }, 400);
  const target = await getPrismaClient().user.findUnique({ where: { id: blockedId }, select: { id: true } });
  if (!target) return c.json({ error: "Person not found." }, 404);
  await getPrismaClient().$transaction([
    getPrismaClient().socialBlock.upsert({
      where: { blockerId_blockedId: { blockerId: user.id, blockedId } },
      create: { blockerId: user.id, blockedId },
      update: {},
    }),
    getPrismaClient().connection.deleteMany({
      where: { OR: [{ requesterId: user.id, addresseeId: blockedId }, { requesterId: blockedId, addresseeId: user.id }] },
    }),
  ]);
  return c.json({ ok: true });
});

router.get("/users/:id/profile", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const personId = c.req.param("id");
  const isSelf = personId === user.id;
  if (!isSelf && (await blockedUserIDs(user.id)).includes(personId)) {
    return c.json({ error: "Profile not found." }, 404);
  }
  const person = await getPrismaClient().user.findUnique({
    where: { id: personId },
    select: socialPersonSelect,
  });
  if (!person) return c.json({ error: "Profile not found." }, 404);
  const relationship = isSelf ? null : await getPrismaClient().connection.findFirst({
    where: {
      OR: [
        { requesterId: user.id, addresseeId: personId },
        { requesterId: personId, addresseeId: user.id },
      ],
    },
  });
  return c.json({
    // Basic identity is already discoverable through People. Milestones still
    // require an accepted connection; opening a profile never creates one.
    person: {
      ...compactPerson(person),
      relationship: relationship ? {
        id: relationship.id,
        status: relationship.status,
        direction: relationship.requesterId === user.id ? "outgoing" : "incoming",
      } : null,
    },
    recognitions: isSelf || relationship?.status === "accepted" ? await recognitionAwards(personId, true) : [],
  });
});

router.delete("/users/:id/block", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  await getPrismaClient().socialBlock.deleteMany({ where: { blockerId: user.id, blockedId: c.req.param("id") } });
  return c.json({ ok: true });
});

router.get("/blocks", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const blocks = await getPrismaClient().socialBlock.findMany({
    where: { blockerId: user.id },
    include: { blocked: { select: socialPersonSelect } },
    orderBy: { createdAt: "desc" },
  });
  return c.json({ blocks: blocks.map((block) => ({ id: block.id, person: compactPerson(block.blocked) })) });
});

router.post("/reports", zValidator("json", reportSchema), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const input = c.req.valid("json");
  const report = await getPrismaClient().socialReport.create({
    data: { reporterId: user.id, ...input, details: input.details || null },
  });
  return c.json({ id: report.id, status: report.status }, 201);
});

router.get("/notifications", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const notifications = await getPrismaClient().socialNotification.findMany({
    where: { recipientId: user.id },
    include: { actor: { select: socialPersonSelect } },
    orderBy: { createdAt: "desc" },
    take: 50,
  });
  const liveShareIDs = notifications
    .filter((notification) => notification.type === "liveCheerInvitation" && notification.objectId)
    .map((notification) => notification.objectId!);
  const activeLiveShares = liveShareIDs.length === 0 ? [] : await getPrismaClient().safetyLiveShare.findMany({
    where: {
      id: { in: liveShareIDs },
      recipients: { some: { recipientId: user.id } },
      status: "active",
      endedAt: null,
      expiresAt: { gt: new Date() },
    },
    select: { id: true },
  });
  const activeLiveShareIDs = new Set(activeLiveShares.map((share) => share.id));
  return c.json({ notifications: notifications.map((notification) => ({
    ...notification,
    actor: notification.actor ? compactPerson(notification.actor) : notification.actor,
  })).filter((notification) => notification.type !== "liveCheerInvitation" || (notification.objectId !== null && activeLiveShareIDs.has(notification.objectId))) });
});

router.post("/notifications/read-all", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  await getPrismaClient().socialNotification.updateMany({
    where: { recipientId: user.id, readAt: null },
    data: { readAt: new Date() },
  });
  return c.json({ ok: true });
});

router.delete("/connections/:id", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const connection = await getPrismaClient().connection.findFirst({
    where: {
      id: c.req.param("id"),
      OR: [{ requesterId: user.id }, { addresseeId: user.id }],
    },
    select: { id: true, requesterId: true, addresseeId: true },
  });
  if (!connection) return c.json({ error: "Connection not found." }, 404);
  await getPrismaClient().connection.delete({ where: { id: connection.id } });
  // Removing a connection also removes it from either person's trusted contacts.
  await getPrismaClient().safetyTrustedContact.deleteMany({
    where: {
      OR: [
        { userId: connection.requesterId, contactId: connection.addresseeId },
        { userId: connection.addresseeId, contactId: connection.requesterId },
      ],
    },
  });
  await dismissSocialNotification(connection.addresseeId, "connectionRequest", connection.id);
  return c.json({ ok: true });
});

router.use("/activity-events", bodyLimit({ maxSize: 16 * 1024 * 1024 }));
router.use("/activity-events/:id", bodyLimit({ maxSize: 16 * 1024 * 1024 }));

router.post("/activity-events", zValidator("json", createActivityEventSchema), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const input = c.req.valid("json");
  if (input.route && !supportsActivityEventRoute(input.activityType, "scheduled")) return c.json({ error: "Routes require a scheduled run." }, 422);
  const startsAt = new Date(input.startsAt);
  if (startsAt <= new Date()) return c.json({ error: "Choose a future date and time." }, 422);
  let groupId: string | null = null;
  let groupTrustPolicy: string | null = null;
  if (input.groupId) {
    const group = await getPrismaClient().socialGroup.findUnique({ where: { id: input.groupId } });
    if (!group || group.lifecycle === "archived" || !group.scheduledActivitiesEnabled) return c.json({ error: "Group activities are not available." }, 422);
    const membership = await assertGroupMember(input.groupId, user.id);
    const canCreate = membership?.role === "owner" || membership?.role === "admin" || group.memberActivityCreation;
    if (!canCreate) return c.json({ error: "Group activity creation is not available to this member." }, 403);
    groupId = input.groupId;
    groupTrustPolicy = group.trustPolicy;
  }
  if (input.recurrence) {
    if (!groupId) return seriesError(c, new SeriesError(422, "Repeating activities require a Group."), "create activity series");
    try {
      const id = await createActivitySeries(user.id, groupId, groupTrustPolicy === "community" ? "public" : "connections", input, input.recurrence, input.idempotencyKey ?? crypto.randomUUID());
      const created = await getPrismaClient().activityEvent.findUniqueOrThrow({ where: { id }, include: activityEventInclude(user.id) });
      return c.json(activityEventPayload(created, user.id, await socialAudience(user.id), true), 201);
    } catch (error) { return seriesError(c, error, "create activity series"); }
  }
  const created = await createActivityEvent({
        creatorId: user.id,
        groupId,
        title: input.title,
        startsAt,
        endsAt: new Date(startsAt.getTime() + input.durationMinutes * 60 * 1000),
        locationName: input.locationName || null,
        latitude: input.latitude ?? null,
        longitude: input.longitude ?? null,
        route: input.route ?? Prisma.DbNull,
        note: input.note || null,
        participationMode: input.participationMode,
        activityPolicy: "fixed",
        activityType: input.activityType,
        visibility: groupTrustPolicy === "community" ? "public" : "connections",
  });
  const activity = await getPrismaClient().activityEvent.findUniqueOrThrow({ where: { id: created.id }, include: activityEventInclude(user.id) });
  return c.json(activityEventPayload(activity, user.id, await socialAudience(user.id), true), 201);
});

// Starts-now creation is idempotent across concurrent devices and never opts into GPS.
router.post("/activity-events/adhoc", zValidator("json", z.object({
  title: z.string().trim().min(1).max(80),
  activityType: z.enum(["running", "cycling", "hiking", "walking", "swimming", "strength", "mobility"]).default("running"),
})), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const input = c.req.valid("json");
  const ensured = await ensureAdhocActivityEvent(user.id, input.title, input.activityType);
  const activity = await getPrismaClient().activityEvent.findUniqueOrThrow({ where: { id: ensured.event.id }, include: activityEventInclude(user.id) });
  console.info("activity_event_adhoc_ensured", { result: "ready" });
  return c.json({ ...activityEventPayload(activity, user.id, await socialAudience(user.id), true), createdForAdhocRequest: ensured.created });
});

router.post("/activity-events/:id/close", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  if (!await closeActivityEvent(c.req.param("id"), user.id)) return c.json({ error: "Activity event not found." }, 404);
  console.info("activity_event_closed", { result: "closed" });
  return c.json({ ok: true });
});

router.patch("/activity-events/:id", zValidator("json", updateActivityEventSchema), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const prisma = getPrismaClient();
  const activity = await prisma.activityEvent.findFirst({ where: { id: c.req.param("id"), creatorId: user.id, status: "scheduled" } });
  if (!activity) return c.json({ error: "Only scheduled activities you created can be edited." }, 404);
  const input = c.req.valid("json");
  if (input.route && !supportsActivityEventRoute(input.activityType ?? activity.activityType, activity.kind)) return c.json({ error: "Routes require a scheduled run." }, 422);
  const startsAt = input.startsAt ? new Date(input.startsAt) : activity.startsAt;
  if (startsAt <= new Date()) return c.json({ error: "Choose a future date and time." }, 422);
  const existingDurationMinutes = Math.max(15, Math.round((activity.endsAt.getTime() - activity.startsAt.getTime()) / 60000));
  const durationMinutes = input.durationMinutes ?? existingDurationMinutes;
  if (activity.groupId) await assertGroupMember(activity.groupId, user.id);
  if (activity.seriesId && input.scope === "this" && activity.startsAt <= new Date()) return seriesError(c, new SeriesError(409, "Only future activities can be edited."), "edit recurring occurrence");
  if (activity.seriesId && await prisma.activityEventParticipant.findFirst({ where: { activityEventId: activity.id, startedAt: { not: null } }, select: { id: true } })) return seriesError(c, new SeriesError(409, "Activities with recorded participation cannot be edited."), "edit recurring occurrence");
  if (activity.seriesId && input.scope !== "this") {
    try {
      const old = await prisma.groupActivitySeries.findUniqueOrThrow({ where: { id: activity.seriesId } });
      await updateActivitySeries(activity.id, user.id, input.scope, {
        title: input.title ?? activity.title, activityType: input.activityType ?? activity.activityType ?? "running",
        startsAt: startsAt.toISOString(), durationMinutes, locationName: input.locationName === undefined ? activity.locationName : input.locationName,
        latitude: input.latitude === undefined ? activity.latitude : input.latitude, longitude: input.longitude === undefined ? activity.longitude : input.longitude,
        route: (input.activityType ?? activity.activityType) !== "running" ? null : input.route,
        note: input.note === undefined ? activity.note : input.note, participationMode: input.participationMode ?? activity.participationMode,
      }, input.stopRepeating ? null : input.recurrence === undefined ? { timeZone: old.timeZone, intervalWeeks: old.intervalWeeks, weekdays: old.weekdays, untilDate: old.untilDate } : input.recurrence);
      const updated = await prisma.activityEvent.findUniqueOrThrow({ where: { id: activity.id }, include: activityEventInclude(user.id) });
      return c.json(activityEventPayload(updated, user.id, await socialAudience(user.id), true));
    } catch (error) { return seriesError(c, error, "update activity series"); }
  }
  if (input.recurrence && !activity.seriesId) return seriesError(c, new SeriesError(422, "Create a new activity to start a repeating series."), "edit activity recurrence");
  const updated = await prisma.activityEvent.update({
    where: { id: activity.id },
    data: {
      ...(activity.seriesId ? { seriesException: true } : {}),
      ...(input.title !== undefined ? { title: input.title } : {}),
      ...(input.activityType !== undefined ? { activityType: input.activityType } : {}),
      ...(input.startsAt !== undefined || input.durationMinutes !== undefined
        ? { startsAt, endsAt: new Date(startsAt.getTime() + durationMinutes * 60 * 1000) }
        : {}),
      ...(input.locationName !== undefined ? { locationName: input.locationName || null } : {}),
      ...(input.latitude !== undefined ? { latitude: input.latitude, longitude: input.longitude } : {}),
      ...activityEventRouteUpdate(input.route, input.activityType ?? activity.activityType),
      ...(input.note !== undefined ? { note: input.note || null } : {}),
      ...(input.participationMode !== undefined ? { participationMode: input.participationMode } : {}),
    },
    include: activityEventInclude(user.id),
  });
  return c.json(activityEventPayload(updated, user.id, await socialAudience(user.id), true));
});

// Standalone and Group activities share organizer ownership and cancellation rules.
router.post("/activity-events/:id/cancel", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const prisma = getPrismaClient();
  const id = c.req.param("id");
  const parsedScope = occurrenceScopeSchema.safeParse(c.req.query("scope") ?? "this");
  if (!parsedScope.success) return c.json({ error: "Unsupported occurrence scope." }, 400);
  const recurring = await prisma.activityEvent.findUnique({ where: { id }, select: { seriesId: true } });
  if (recurring?.seriesId) {
    try {
      await cancelActivitySeries(id, user.id, parsedScope.data);
      const activity = await prisma.activityEvent.findUniqueOrThrow({ where: { id }, include: activityEventInclude(user.id) });
      return c.json(activityEventPayload(activity, user.id, await socialAudience(user.id), true));
    } catch (error) { return seriesError(c, error, "cancel activity series"); }
  }
  const outcome = await prisma.$transaction(async (tx) => {
    const event = await tx.activityEvent.findUnique({ where: { id }, select: { id: true, creatorId: true, groupId: true, status: true, title: true } });
    if (!event) return "not_found";
    const groupRole = event.groupId
      ? (await tx.groupMember.findUnique({ where: { groupId_userId: { groupId: event.groupId, userId: user.id } }, select: { role: true, status: true } }))
      : null;
    const canCancel = event.creatorId === user.id || (groupRole?.status === "active" && ["owner", "admin"].includes(groupRole.role));
    if (!canCancel) return "not_found";
    if (event.status === "cancelled") return "cancelled";
    const changed = await tx.activityEvent.updateMany({
      where: { id, status: "scheduled", startsAt: { gt: new Date() } },
      data: { status: "cancelled" },
    });
    if (!changed.count) {
      const current = await tx.activityEvent.findUnique({ where: { id }, select: { status: true } });
      return current?.status === "cancelled" ? "cancelled" : "too_late";
    }
    await tx.liveGroupSession.updateMany({ where: { activityEventId: id, status: "active" }, data: { status: "ended", endedAt: new Date() } });
    const [participants, invitations] = await Promise.all([
      tx.activityEventParticipant.findMany({ where: { activityEventId: id, status: { in: ["going", "participating"] }, userId: { not: null } }, select: { userId: true } }),
      tx.invitation.findMany({ where: { activityEventId: id, status: "pending" }, select: { id: true, recipientId: true } }),
    ]);
    await tx.invitation.updateMany({ where: { activityEventId: id, status: "pending" }, data: { status: "cancelled", expiresAt: new Date() } });
    await tx.socialNotification.deleteMany({ where: { type: "runInvitation", objectId: { in: invitations.map((invite) => invite.id) } } });
    const recipients = new Set([...participants.flatMap((p) => p.userId ? [p.userId] : []), ...invitations.flatMap((invite) => invite.recipientId ? [invite.recipientId] : [])]);
    recipients.delete(user.id);
    await tx.socialNotification.createMany({
      data: [...recipients].map((recipientId) => ({ recipientId, actorId: user.id, type: "activityEventCancelled", objectId: id, message: `${event.title} has been cancelled.`, dedupeKey: `activityEventCancelled:${id}:${recipientId}` })),
      skipDuplicates: true,
    });
    return "cancelled";
  });
  if (outcome === "not_found") return c.json({ error: "Activity event not found." }, 404);
  if (outcome === "too_late") return c.json({ error: "Only activities that have not started can be cancelled." }, 409);
  const activity = await prisma.activityEvent.findUniqueOrThrow({ where: { id }, include: activityEventInclude(user.id) });
  return c.json(activityEventPayload(activity, user.id, await socialAudience(user.id), true));
});

// Sensitive organizer-only link lookup. Reads never renew/create rooms or invitations.
router.get("/activity-events/open-room", async (c) => {
  c.header("Cache-Control", "no-store");
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const eventId = c.req.query("activityEventId");
  if (eventId !== undefined && !eventId.trim()) return c.json({ error: "Activity event ID is required." }, 400);
  const result = await existingOpenRoomInvitation(user.id, eventId);
  if (result.status === "not_found") {
    if (!eventId) return c.json({ room: null });
    return c.json({ error: "Activity event not found." }, 404);
  }
  if (result.status === "unavailable") return c.json({ error: "Activity unavailable." }, 409);
  return c.json({ room: { activityEventId: result.activityEventId, invitationURL: result.invitationURL } });
});

router.get("/activity-events/:id", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const audience = await socialAudience(user.id);
  const activity = await visibleActivityEvent(user.id, audience.connections, c.req.param("id"));
  if (!activity) return c.json({ error: "Activity event not found." }, 404);
  await refreshActivityEventStatus(activity);
  const guestProjection = await guestCaptainProjection(activity.id, user.id);
  return c.json({ ...activityEventPayload(activity, user.id, audience, true, !!guestProjection), weeklyGuests: guestProjection?.weeklyGuests ?? null });
});

router.post("/activity-events/:id/arrival", zValidator("json", z.object({ arrived: z.boolean() })), c => updatePersonalAttendance(c, c.req.param("id"), c.req.valid("json")));
router.post("/activity-events/:id/finish", zValidator("json", z.object({ finished: z.boolean() })), c => updatePersonalAttendance(c, c.req.param("id"), c.req.valid("json")));

async function updatePersonalAttendance(c: Context<AppEnv>, id: string, change: { arrived: boolean } | { finished: boolean }) {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const connections = await acceptedConnectionIDs(user.id);
  const activity = await visibleActivityEvent(user.id, connections, id);
  if (!activity) return c.json({ error: "Activity event not found." }, 404);
  const result = await getPrismaClient().$transaction(async tx => {
    // Use the same event lock as browser signups, cancellation and reconciliation.
    await tx.$queryRaw`SELECT "id" FROM "ActivityEvent" WHERE "id" = ${id} FOR UPDATE`;
    const event = await eligibleActivityEvent(user.id, id, tx);
    if (!event) return "ineligible";
    const participant = await tx.activityEventParticipant.findUnique({ where: { activityEventId_userId: { activityEventId: id, userId: user.id } } });
    return changeEventAttendance(tx, event, participant, change, new Date());
  });
  if (result === "ineligible") return c.json({ error: "Activity unavailable." }, 403);
  if (result === "unchanged") return c.json({ ok: true });
  if (result !== "updated") {
    if (result === "undo_finish_first") return c.json({ error: "Undo finish before undoing arrival." }, 409);
    if (result === "arrival_required") return c.json({ error: "Check in before changing finish status." }, 409);
    const message = "arrived" in change
      ? "Arrival check-in is available to in-person participants from 30 minutes before the start until the scheduled end."
      : "Finish is available to in-person participants from 30 minutes before the start until the scheduled end.";
    return c.json({ error: message }, 409);
  }
  if ("finished" in change) console.info("[analytics] activity_event_personal_finish", { result: change.finished ? "finish" : "undoFinish" });
  return c.json({ ok: true });
}

router.post("/activity-events/:id/rsvp", zValidator("json", attendanceModeSchema), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const connections = await acceptedConnectionIDs(user.id);
  const activity = await visibleActivityEvent(user.id, connections, c.req.param("id"));
  if (!activity) return c.json({ error: "Activity event not found." }, 404);
  if (!(await eligibleActivityEvent(user.id, activity.id))) return c.json({ error: "Activity unavailable." }, 403);
  await refreshActivityEventStatus(activity);
  const attendanceMode = c.req.valid("json").attendanceMode;
  const result = await getPrismaClient().$transaction(async tx => {
    await tx.$queryRaw`SELECT "id" FROM "ActivityEvent" WHERE "id" = ${activity.id} FOR UPDATE`;
    const event = await eligibleActivityEvent(user.id, activity.id, tx);
    if (!event) return "ineligible";
    if (!rsvpIsOpen(event, new Date())) return "unavailable";
    if (attendanceMode === "virtual" && event.participationMode !== "hybrid") return "in_person_only";
    const identity = { activityEventId: activity.id, userId: user.id };
    return saveEventAttendance(tx, { activityEventId_userId: identity }, identity, attendanceMode);
  });
  if (result === "ineligible") return c.json({ error: "Activity unavailable." }, 403);
  if (result === "unavailable") return c.json({ error: "Activity unavailable." }, 409);
  if (result === "in_person_only") return c.json({ error: "This activity is in-person only." }, 422);
  if (activity.creatorId !== user.id) {
    await createSocialNotification(activity.creatorId, user.id, "activityEventJoined", activity.id, `${user.displayName} joined ${activity.title}.`);
  }
  await awardRecognition(user.id, "relayPlayer", {
    sourceType: "social",
    sourceReferenceId: `activityEvent:${activity.id}`,
  });
  const { guestBrowserDigest, guestIndex, guestRunner, weeklyGuestId, ...participant } = result;
  return c.json(participant);
});

router.delete("/activity-events/:id/rsvp", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const activity = await getPrismaClient().activityEvent.findUnique({ where: { id: c.req.param("id") } });
  if (!activity || activity.creatorId === user.id) return c.json({ error: "The creator cannot leave this activity." }, 422);
  await leaveActivityEvent(activity.id, user.id);
  return c.json({ ok: true });
});

router.post("/activity-events/:id/invitations", zValidator("json", z.object({ recipientUserId: z.string().optional(), scope: z.enum(["occurrence", "series"]).optional() })), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const recipientId = c.req.valid("json").recipientUserId;
  if (c.req.valid("json").scope === "series") {
    if (recipientId) return c.json({ error: "Series invitations cannot target a recipient." }, 422);
    const { setGuestLink, seriesInvitation, GuestError } = await import("../services/weeklyRunGuests.js");
    try {
      const state = await setGuestLink(c.req.param("id"), user.id, true);
      const token = state?.invitationURL?.split("/").at(-1);
      const invitation = token ? await seriesInvitation(token) : null;
      if (!invitation || !token) return c.json({ error: "Activity unavailable." }, 409);
      return c.json({ id: invitation.id, token, url: state?.invitationURL, status: "pending" }, 201);
    } catch (error) {
      if (error instanceof GuestError) return c.json({ error: error.message }, error.status);
      throw error;
    }
  }
  if (recipientId && !(await acceptedConnectionIDs(user.id)).includes(recipientId)) return c.json({ error: "Connect with this person before inviting them." }, 403);
  const activity = await getPrismaClient().activityEvent.findUnique({ where: { id: c.req.param("id") } });
  if (!activity) return c.json({ error: "Activity event not found." }, 404);
  const invitation = await createEventInvitation(activity.id, user.id, recipientId, `${user.displayName} invited you to ${activity.title}.`);
  if (!invitation) return c.json({ error: "Activity unavailable." }, 409);
  return c.json({ id: invitation.id, token: invitation.token, url: invitation.url, status: invitation.status }, 201);
});

router.post("/activity-events/:id/invitations/batch", zValidator("json", invitationBatchSchema), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const activity = await getPrismaClient().activityEvent.findFirst({ where: { id: c.req.param("id"), creatorId: user.id } });
  if (!activity || !activityEventCapabilities(activity, user.id).canInvite) return c.json({ error: "Activity event not found." }, 404);
  const connectionIds = new Set(await acceptedConnectionIDs(user.id));
  const groupMemberIds = activity.groupId
    ? new Set((await getPrismaClient().groupMember.findMany({ where: { groupId: activity.groupId, status: "active" }, select: { userId: true } })).map((member) => member.userId))
    : new Set<string>();
  const recipientIds: string[] = [];
  for (const recipientId of [...new Set(c.req.valid("json").recipientUserIds)]) {
    if (connectionIds.has(recipientId)) {
      recipientIds.push(recipientId);
      continue;
    }
    if (activity.groupId && groupMemberIds.has(recipientId)) {
      try {
        await assertGroupMember(activity.groupId, recipientId);
        recipientIds.push(recipientId);
      } catch {
        // A newly blocked or departed Group member is not eligible for this event invitation.
      }
    }
  }
  const invitations = [];
  for (const recipientId of recipientIds) {
    const existing = await getPrismaClient().invitation.findFirst({ where: { activityEventId: activity.id, recipientId, status: "pending" } });
    if (existing) { invitations.push({ id: existing.id, recipientUserId: recipientId, status: "alreadyInvited" }); continue; }
    const created = await createEventInvitation(activity.id, user.id, recipientId, `${user.displayName} invited you to ${activity.title}.`);
    if (!created) return c.json({ error: "Activity unavailable." }, 409);
    invitations.push({ id: created.id, recipientUserId: recipientId, status: "sent" });
  }
  return c.json({ invitations }, 201);
});

router.delete("/activity-events/:activityEventId/invitations/:invitationId", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const invitation = await getPrismaClient().invitation.findFirst({
    where: {
      id: c.req.param("invitationId"),
      activityEventId: c.req.param("activityEventId"),
      senderId: user.id,
      status: "pending",
      activityEvent: { creatorId: user.id, closedAt: null, OR: [{ kind: "adhoc" }, { status: "scheduled" }] },
    },
  });
  if (!invitation) return c.json({ error: "Invitation not found." }, 404);
  await getPrismaClient().$transaction([
    getPrismaClient().socialNotification.deleteMany({
      where: { recipientId: invitation.recipientId ?? undefined, type: "runInvitation", objectId: invitation.id },
    }),
    getPrismaClient().invitation.delete({ where: { id: invitation.id } }),
  ]);
  return c.json({ ok: true });
});

router.post("/invitations/:id/accept", zValidator("json", attendanceModeSchema), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const invitation = await acceptEventInvitation(user.id, { id: c.req.param("id") }, c.req.valid("json").attendanceMode);
  if (!invitation?.activityEventId) return c.json({ error: "Invitation not found." }, 404);
  await dismissSocialNotification(user.id, "runInvitation", invitation.id);
  if (invitation.newlyJoined) await createSocialNotification(invitation.senderId, user.id, "invitationAccepted", invitation.activityEventId, `${user.displayName} accepted your activity invitation.`);
  await awardRecognition(user.id, "relayPlayer", {
    sourceType: "social",
    sourceReferenceId: `activityEvent:${invitation.activityEventId}`,
  });
  return c.json({ ok: true });
});

router.post("/invitations/:id/decline", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const invitation = await getPrismaClient().invitation.findFirst({ where: { id: c.req.param("id"), recipientId: user.id, status: "pending" } });
  if (!invitation?.activityEventId) return c.json({ error: "Invitation not found." }, 404);
  await getPrismaClient().$transaction([
    getPrismaClient().invitation.update({ where: { id: invitation.id }, data: { status: "declined" } }),
    getPrismaClient().activityEventParticipant.updateMany({ where: { activityEventId: invitation.activityEventId, userId: user.id }, data: { status: "left", arrivedAt: null, finishedAt: null, voiceEndedAt: new Date() } }),
    getPrismaClient().socialNotification.deleteMany({ where: { recipientId: user.id, type: "runInvitation", objectId: invitation.id } }),
  ]);
  return c.json({ status: "declined", activityEventId: invitation.activityEventId });
});

// Read-only routing context; receiving a link never accepts or enables GPS.
router.get("/invitations/token/:token", async (c) => {
  c.header("Cache-Control", "private, no-store");
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  if (c.req.query("review") === "true") {
    const preview = await activityEventInvitationReview(user.id, c.req.param("token"));
    if (!preview) return c.json({ error: "Invitation not found." }, 404);
    return c.json(preview);
  }
  const invitation = await eligibleEventInvitation(user.id, { token: c.req.param("token") });
  if (!invitation?.activityEvent) return c.json({ error: "Invitation not found." }, 404);
  return c.json({ kind: invitation.activityEvent.kind });
});

router.post("/invitations/token/:token/accept", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const body = await c.req.json().catch(() => ({}));
  const invitation = await acceptEventInvitation(user.id, { token: c.req.param("token") }, undefined, typeof body.eventId === "string" ? body.eventId : undefined, typeof body.startsAt === "string" ? body.startsAt : undefined);
  if (!invitation?.activityEvent) return c.json({ error: "Invitation not found." }, 404);
  const eventId = invitation.activityEvent.id;
  if (invitation.newlyJoined && invitation.senderId !== user.id) {
    await createSocialNotification(invitation.senderId, user.id, "activityEventJoined", invitation.activityEvent.id, `${user.displayName} joined ${invitation.activityEvent.title}.`);
  }
  await awardRecognition(user.id, "relayPlayer", {
    sourceType: "social",
    sourceReferenceId: `activityEvent:${invitation.activityEvent.id}`,
  });
  return c.json({ ok: true, activityEventId: eventId });
});

router.post("/activity-events/:id/link-activity", zValidator("json", linkActivityEventSchema), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const recorded = await linkRecordedActivity(user.id, c.req.param("id"), c.req.valid("json").activityId);
  if (!recorded) return c.json({ error: "Activity or participation not found." }, 404);
  return c.json({ ok: true });
});

router.post("/activity-events/:id/start", zValidator("json", z.object({ startedAt: z.string().datetime().optional() })), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const event = await eligibleActivityEvent(user.id, c.req.param("id"));
  const suppliedStart = c.req.valid("json").startedAt;
  const startedAt = suppliedStart ? new Date(suppliedStart) : new Date();
  const validOfflineStart = event && suppliedStart && startedAt.getTime() <= Date.now()
    && startedAt.getTime() >= event.startsAt.getTime() - 24 * 60 * 60 * 1000
    && startedAt <= event.endsAt;
  if (!event || event.status === "cancelled") return c.json({ error: "Activity unavailable." }, 403);
  const existing = await getPrismaClient().activityEventParticipant.findUnique({ where: { activityEventId_userId: { activityEventId: event.id, userId: user.id } } });
  if (!existing?.startedAt && !validOfflineStart && !["scheduled", "active"].includes(event.status)) return c.json({ error: "Activity unavailable." }, 403);
  if (!existing?.startedAt && !await startEventParticipation(user.id, event.id, startedAt)) return c.json({ error: "Activity unavailable." }, 403);
  return c.json({ ok: true });
});

router.post("/activity-events/:id/no-recording", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const result = await getPrismaClient().activityEventParticipant.updateMany({
    where: { activityEventId: c.req.param("id"), userId: user.id, startedAt: { not: null } },
    data: { outcome: "no_recording", recordedActivityId: null, resolvedAt: new Date(), voiceEndedAt: new Date() },
  });
  if (!result.count) return c.json({ error: "Participation not found." }, 404);
  const activity = await getPrismaClient().activityEvent.findUnique({
    where: { id: c.req.param("id") },
    include: { participants: true },
  });
  if (activity) await refreshActivityEventStatus(activity);
  return c.json({ ok: true });
});

router.get("/activity-events/:id/results", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const audience = await socialAudience(user.id);
  const activity = await visibleActivityEvent(user.id, audience.connections, c.req.param("id"));
  if (!activity) return c.json({ error: "Activity event not found." }, 404);
  const status = await refreshActivityEventStatus(activity);
  const currentParticipant = activity.participants.find((participant: any) => participant.userId === user.id && participant.status === "going");
  const invited = activity.invitations.some((invitation: any) => invitation.recipientId === user.id && ["pending", "accepted"].includes(invitation.status));
  if (activity.group?.trustPolicy === "community" && !currentParticipant && !invited && activity.creatorId !== user.id) {
    return c.json({ activityEventId: activity.id, status, goingCount: activity.participants.filter((participant: any) => participant.status === "going").length, resolvedCount: activity.participants.filter((participant: any) => participant.outcome).length, participants: [] });
  }
  return c.json(activityEventResultsPayload(activity, user.id, audience, status));
});

router.post("/referrals", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const code = await ensurePersonalReferralCode(getPrismaClient(), user.id);
  const referral = await getPrismaClient().referralLink.findUniqueOrThrow({ where: { creatorId: user.id } });
  return c.json({
    code,
    url: `${publicWebBaseURL()}/invite/r/${code}`,
    clickCount: referral.clickCount,
    claimCount: referral.claimCount,
  });
});

router.post("/referrals/:code/claim", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  try {
    const claim = await claimReferral(getPrismaClient(), user.id, c.req.param("code"));
    return c.json({ claimed: true, rewardDays: claim.inviteeRewardDays });
  } catch (error) {
    if (error instanceof RewardCodeError) {
      return c.json({ claimed: false, reason: error.code }, error.code.includes("already") ? 409 : 422);
    }
    throw error;
  }
});

router.post("/activity-shares", zValidator("json", z.object({ activityId: z.string().min(1), caption: z.string().trim().max(1000).nullable().optional(), visibility: z.enum(["connections", "public"]).default("connections"), hideRouteEndpoints: z.boolean().optional() })), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const input = c.req.valid("json");
  if (input.hideRouteEndpoints !== undefined && !socialRoutePrivacyPolicy({ visibility: input.visibility, hideRouteEndpoints: input.hideRouteEndpoints }).canEditMapVisibility) {
    console.info("social_map_visibility_update_rejected", { operation: "activity_share", reason: "connections_masking_paused", status: 409 });
    return c.json({ error: "Map visibility changes are paused for Connections posts." }, 409);
  }
  if (input.caption && !isAcceptableText(input.caption)) return c.json({ error: "Please revise the caption before sharing." }, 422);
  const activity = await getPrismaClient().activity.findFirst({
    where: { id: input.activityId, userId: user.id, deletedAt: null },
    include: { _count: { select: { photos: true } } },
  });
  if (!activity) return c.json({ error: "Activity not found." }, 404);
  const existingPost = await getPrismaClient().post.findFirst({ where: { userId: user.id, activityId: activity.id } });
  const post = existingPost
    ? await getPrismaClient().post.update({
        where: { id: existingPost.id },
        data: { caption: input.caption ?? null, visibility: input.visibility, hideRouteEndpoints: input.hideRouteEndpoints },
        include: socialPostInclude,
      })
    : await getPrismaClient().post.create({
        data: { userId: user.id, activityId: activity.id, caption: input.caption ?? null, visibility: input.visibility, hideRouteEndpoints: input.hideRouteEndpoints, indoorArea: newSocialIndoorArea(activity.clientData) },
        include: socialPostInclude,
      });
  if (activity._count.photos > 0) {
    await awardRecognition(user.id, "photoFinish", {
      sourceType: "social",
      sourceActivityClientId: activity.clientActivityId,
      sourceReferenceId: post.id,
    });
  }
  return c.json(await postPayload(post, user.id), existingPost ? 200 : 201);
});

router.patch("/posts/:id/map-visibility", zValidator("json", z.object({ hideRouteEndpoints: z.boolean() })), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  try {
    const existing = await getPrismaClient().post.findFirst({
      where: { id: c.req.param("id"), userId: user.id, deletedAt: null, activity: { deletedAt: null } },
      select: { visibility: true, hideRouteEndpoints: true },
    });
    if (!existing) return c.json({ error: "Post not found." }, 404);
    if (!socialRoutePrivacyPolicy(existing).canEditMapVisibility) {
      console.info("social_map_visibility_update_rejected", { operation: "map_visibility", reason: "connections_masking_paused", status: 409 });
      return c.json({ error: "Map visibility changes are paused for Connections posts." }, 409);
    }
    const post = await getPrismaClient().post.update({
      where: { id: c.req.param("id"), userId: user.id, visibility: existing.visibility, deletedAt: null, activity: { deletedAt: null } },
      data: { hideRouteEndpoints: c.req.valid("json").hideRouteEndpoints },
      include: socialPostInclude,
    });
    return c.json(await postPayload(post, user.id));
  } catch (error) {
    if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2025") {
      return c.json({ error: "Post not found." }, 404);
    }
    throw error;
  }
});

router.put("/posts/:id/cheer", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const post = await visiblePost(c.req.param("id"), user.id);
  if (!post) return c.json({ error: "Post not found." }, 404);
  const reaction = await getPrismaClient().reaction.upsert({ where: { userId_postId: { userId: user.id, postId: post.id } }, create: { userId: user.id, postId: post.id, type: "heart" }, update: { type: "heart" } });
  if (post.userId !== user.id) await createSocialNotification(post.userId, user.id, "cheer", post.id, `${user.displayName} cheered your activity.`);
  const calendar = recognitionCalendarContext(c);
  await evaluateGoodTeammate(user.id, new Date(), calendar.timeZoneIdentifier, calendar.firstWeekday);
  return c.json(reaction);
});

router.get("/posts/:id/photos", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const visible = await visiblePost(c.req.param("id"), user.id);
  if (!visible) return c.json({ error: "Post not found." }, 404);
  const post = await getPrismaClient().post.findUnique({
    where: { id: visible.id },
    select: {
      visibility: true,
      hideRouteEndpoints: true,
      activity: {
        select: {
          clientData: true,
          photos: {
            select: {
              id: true,
              clientPhotoId: true,
              takenAt: true,
              paceAtShot: true,
              hrAtShot: true,
              distAtShot: true,
              lat: true,
              lng: true,
              captureContext: true,
            },
            orderBy: { takenAt: "asc" },
          },
        },
      },
    },
  });
  const photos = post?.activity?.photos ?? [];
  return c.json({
    photos: socialFeedPhotoMetadata(photos, photos.length, photos.length, post?.activity?.clientData, post ? socialRoutePrivacyPolicy(post).hideRouteEndpoints : true).photos,
  });
});

router.delete("/posts/:id/cheer", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const post = await visiblePost(c.req.param("id"), user.id);
  if (!post) return c.json({ error: "Post not found." }, 404);
  await getPrismaClient().reaction.deleteMany({ where: { userId: user.id, postId: post.id } });
  return c.json({ ok: true });
});

router.post("/posts/:id/reactions", zValidator("json", reactionSchema), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const post = await visiblePost(c.req.param("id"), user.id);
  if (!post) return c.json({ error: "Post not found." }, 404);
  const reaction = await getPrismaClient().reaction.upsert({ where: { userId_postId: { userId: user.id, postId: post.id } }, create: { userId: user.id, postId: post.id, type: c.req.valid("json").type }, update: { type: c.req.valid("json").type } });
  const calendar = recognitionCalendarContext(c);
  await evaluateGoodTeammate(user.id, new Date(), calendar.timeZoneIdentifier, calendar.firstWeekday);
  return c.json(reaction);
});

router.get("/posts/:id/comments", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const post = await visiblePost(c.req.param("id"), user.id);
  if (!post) return c.json({ error: "Post not found." }, 404);
  const comments = await getPrismaClient().comment.findMany({
    where: { postId: post.id },
    include: { author: { select: socialPersonSelect } },
    orderBy: { createdAt: "asc" },
  });
  return c.json({ comments: comments.map((comment) => commentPayload(comment, user.id, post.userId)) });
});

router.post("/posts/:id/comments", zValidator("json", commentSchema), async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const post = await visiblePost(c.req.param("id"), user.id);
  if (!post) return c.json({ error: "Post not found." }, 404);
  const body = c.req.valid("json").body;
  if (!isAcceptableText(body)) return c.json({ error: "Please revise the comment before posting." }, 422);
  const comment = await getPrismaClient().comment.create({
    data: { postId: post.id, authorId: user.id, body },
    include: { author: { select: socialPersonSelect } },
  });
  if (post.userId !== user.id) await createSocialNotification(post.userId, user.id, "comment", post.id, `${user.displayName} commented on your activity.`);
  const calendar = recognitionCalendarContext(c);
  await evaluateGoodTeammate(user.id, new Date(), calendar.timeZoneIdentifier, calendar.firstWeekday);
  return c.json(commentPayload(comment, user.id, post.userId), 201);
});

router.delete("/comments/:id", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const comment = await getPrismaClient().comment.findUnique({
    where: { id: c.req.param("id") },
    include: { post: { select: { userId: true } } },
  });
  if (!comment || (comment.authorId !== user.id && comment.post.userId !== user.id)) {
    return c.json({ error: "Comment not found." }, 404);
  }
  await getPrismaClient().comment.delete({ where: { id: comment.id } });
  return c.json({ ok: true });
});

router.delete("/posts/:id", async (c) => {
  const user = await requireSocialUser(c);
  if (user instanceof Response) return user;
  const result = await getPrismaClient().post.updateMany({
    where: { id: c.req.param("id"), userId: user.id, deletedAt: null },
    data: { deletedAt: new Date() },
  });
  if (!result.count) return c.json({ error: "Post not found." }, 404);
  return c.json({ ok: true });
});

async function requireSocialUser(c: Context<AppEnv>) {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  if (!user) return c.json({ error: "Authentication required." }, 401);
  return user;
}

function recognitionCalendarContext(c: Context<AppEnv>) {
  return {
    timeZoneIdentifier: c.req.header("X-Plainstride-Time-Zone"),
    firstWeekday: Number(c.req.header("X-Plainstride-First-Weekday") ?? 2),
  };
}

type SocialAudience = { connections: string[]; blocked: ReadonlySet<string> };

async function acceptedConnectionIDs(userId: string) {
  return (await socialAudience(userId)).connections;
}

// Keep both sides of a block with the same connection snapshot for every roster projection.
async function socialAudience(userId: string): Promise<SocialAudience> {
  const [connections, blockedIDs] = await Promise.all([
    getPrismaClient().connection.findMany({ where: { status: "accepted", OR: [{ requesterId: userId }, { addresseeId: userId }] } }),
    blockedUserIDs(userId),
  ]);
  const blocked = new Set(blockedIDs);
  return {
    blocked,
    connections: connections
      .map((connection) => connection.requesterId === userId ? connection.addresseeId : connection.requesterId)
      .filter((id) => !blocked.has(id)),
  };
}

async function blockedUserIDs(userId: string) {
  const blocks = await getPrismaClient().socialBlock.findMany({
    where: { OR: [{ blockerId: userId }, { blockedId: userId }] },
    select: { blockerId: true, blockedId: true },
  });
  return blocks.map((block) => block.blockerId === userId ? block.blockedId : block.blockerId);
}

type ConnectionRequestOutcome =
  | {
      ok: true;
      connection: Awaited<ReturnType<ReturnType<typeof getPrismaClient>["connection"]["create"]>>;
      created: boolean;
      result: "requested" | "already_pending" | "incoming_pending" | "already_connected";
    }
  | { ok: false; status: 400 | 404; error: string };

async function createConnectionRequest(
  requester: { id: string; displayName: string },
  addresseeId: string
): Promise<ConnectionRequestOutcome> {
  if (addresseeId === requester.id) {
    return { ok: false, status: 400, error: "You cannot connect to yourself." };
  }
  const addressee = await getPrismaClient().user.findUnique({
    where: { id: addresseeId },
    select: { id: true },
  });
  if (!addressee || (await blockedUserIDs(requester.id)).includes(addresseeId)) {
    return { ok: false, status: 404, error: "Person not found." };
  }
  const existing = await getPrismaClient().connection.findFirst({
    where: {
      OR: [
        { requesterId: requester.id, addresseeId },
        { requesterId: addresseeId, addresseeId: requester.id },
      ],
    },
  });
  if (existing) {
    const result = existing.status === "accepted"
      ? "already_connected"
      : existing.requesterId === requester.id
        ? "already_pending"
        : "incoming_pending";
    return { ok: true, connection: existing, created: false, result };
  }
  const connection = await getPrismaClient().connection.create({
    data: { requesterId: requester.id, addresseeId },
  });
  await createSocialNotification(
    addresseeId,
    requester.id,
    "connectionRequest",
    connection.id,
    `${requester.displayName} wants to connect.`
  );
  return { ok: true, connection, created: true, result: "requested" };
}

async function createSocialNotification(recipientId: string, actorId: string, type: string, objectId: string, message: string) {
  const notification = await getPrismaClient().socialNotification.create({
    data: { recipientId, actorId, type, objectId, message },
  });
  void deliverPushNotification(notification).catch((error) => {
    console.error("[push] notification delivery failed", {
      notificationId: notification.id,
      category: "provider_unavailable",
      retryable: true,
      errorType: error instanceof Error ? error.name : "UnknownError",
    });
  });
}

async function dismissSocialNotification(recipientId: string, type: string, objectId: string) {
  await getPrismaClient().socialNotification.deleteMany({
    where: { recipientId, type, objectId },
  });
}

const socialPersonSelect = {
  id: true,
  username: true,
  displayName: true,
  avatarUrl: true,
} as const;

const socialActivitySelect = {
  id: true,
  type: true,
  title: true,
  startedAt: true,
  endedAt: true,
  durationSecs: true,
  distanceM: true,
  elevationM: true,
  avgPace: true,
  energyKilocalories: true,
  clientActivityId: true,
  companionType: true,
  routeBlob: true,
  routeMetadata: true,
} as const;

const socialPostActivitySelect = {
  ...socialActivitySelect,
  dogLinks: activityDogSelect,
  clientData: true,
  photos: {
    select: {
      id: true,
      clientPhotoId: true,
      storageKey: true,
      takenAt: true,
      paceAtShot: true,
      hrAtShot: true,
      distAtShot: true,
      lat: true,
      lng: true,
      captureContext: true,
    },
    orderBy: { takenAt: "asc" as const },
  },
  _count: { select: { photos: true } },
} as const;

function connectionPayload(
  connection: {
    id: string;
    status: string;
    requesterId: string;
    requester: { id: string; username: string; displayName: string; avatarUrl: string | null };
    addressee: { id: string; username: string; displayName: string; avatarUrl: string | null };
  },
  userId: string,
  activeUserIDs: Set<string> = new Set(),
) {
  const isOutgoing = connection.requesterId === userId;
  const person = isOutgoing ? connection.addressee : connection.requester;
  return {
    id: connection.id,
    status: connection.status,
    direction: isOutgoing ? "outgoing" : "incoming",
    person: compactPerson(person),
    isInActiveWorkout: connection.status === "accepted" && activeUserIDs.has(person.id),
  };
}

const socialPostInclude = {
  user: { select: socialPersonSelect },
  activity: { select: socialPostActivitySelect },
  reactions: { select: { id: true, userId: true, type: true, user: { select: socialPersonSelect } }, orderBy: { createdAt: "asc" as const } },
  comments: {
    include: { author: { select: socialPersonSelect } },
    orderBy: { createdAt: "asc" as const },
    take: 2,
  },
  _count: { select: { comments: true } },
} as const;

async function postPayload(
  post: any,
  currentUserId: string,
  recognitions?: ActivityRecognitionPayload[],
) {
  const resolvedRecognitions = recognitions ?? (post.activity?.clientActivityId
    ? (await activityRecognitionsForActivities([{
        userId: post.userId,
        clientActivityId: post.activity.clientActivityId,
      }], currentUserId)).get(activityRecognitionKey(post.userId, post.activity.clientActivityId)) ?? []
    : []);
  let eventAttribution: Record<string, unknown> | null = null;
  if (post.activity) {
    const participation = await getPrismaClient().activityEventParticipant.findUnique({ where: { recordedActivityId: post.activity.id } });
    if (participation) {
      const connections = await acceptedConnectionIDs(currentUserId);
      const event = await visibleActivityEvent(currentUserId, connections, participation.activityEventId);
      if (event && await eligibleActivityEvent(currentUserId, event.id)) {
        const blocked = await blockedUserIDs(currentUserId);
        eventAttribution = { id: event.id, title: event.title, groupName: event.group?.name ?? null,
          participants: event.participants.filter((p: any) => p.startedAt && p.user && p.userId !== post.userId && !blocked.includes(p.userId)).map((p: any) => ({ person: compactPerson(p.user), attendanceMode: p.attendanceMode })) };
      } else {
        eventAttribution = { id: null, title: null, groupName: null, participants: [] };
      }
    }
  }
  const routePrivacy = socialRoutePrivacyPolicy(post);
  const hasOutdoorRoute = post.activity?.routeBlob?.length > 0 && !isIndoorActivity(post.activity.clientData);
  const activity = post.activity
    ? {
        ...post.activity,
        dogs: activityDogSnapshots(post.activity.companionType, post.activity.dogLinks),
        dogLinks: undefined,
        ...socialIndoorPresentation(post.activity.clientData, post.indoorArea),
        route: hasOutdoorRoute ? socialRoutePayload(post.activity.routeBlob, post.activity.routeMetadata, routePrivacy.hideRouteEndpoints) : null,
        routeBlob: undefined,
        routeMetadata: undefined,
        _count: undefined,
        clientData: undefined,
        ...socialFeedPhotoMetadata(
          post.activity.photos,
          post.activity._count?.photos ?? post.activity.photos.length,
          undefined,
          post.activity.clientData,
          routePrivacy.hideRouteEndpoints,
        ),
        recognitions: resolvedRecognitions,
        eventAttribution,
      }
    : null;
  return {
    id: post.id,
    caption: post.caption,
    createdAt: post.createdAt,
    visibility: post.visibility,
    isCurrentUser: post.userId === currentUserId,
    hideRouteEndpoints: hasOutdoorRoute && routePrivacy.canEditMapVisibility ? post.hideRouteEndpoints : undefined,
    user: compactPerson(post.user),
    activity,
    reactionCount: post.reactions.length,
    cheers: post.reactions.map((reaction: { user?: unknown }) => cheererPayload(reaction.user)),
    currentUserCheered: post.reactions.some((reaction: { userId: string }) => reaction.userId === currentUserId),
    commentCount: post._count.comments,
    comments: post.comments.map((comment: any) => commentPayload(comment, currentUserId, post.userId)),
  };
}

function socialRoutePayload(routeBlob: Uint8Array | null | undefined, routeMetadata: unknown, hideRouteEndpoints: boolean) {
  const route = decodeStoredActivityRoute(routeBlob, routeMetadata);
  if (!route || route.points.length < 2) return null;
  const sourcePoints = route.points.filter((point) => (
    Number.isFinite(point.latitude)
    && Number.isFinite(point.longitude)
    && point.latitude >= -90
    && point.latitude <= 90
    && point.longitude >= -180
    && point.longitude <= 180
  ));
  if (sourcePoints.length < 2) return null;
  const simplify = (points: typeof sourcePoints) => simplifySocialRoute(points, socialRoutePreviewMaxPoints);
  const points = hideRouteEndpoints
    ? protectSocialRoute(sourcePoints, simplify, socialRoutePreviewMaxPoints)
    : simplify(sourcePoints);
  if (points.length < 2) return null;
  const boundsPoints = hideRouteEndpoints ? points : sourcePoints;
  const bounds = boundsPoints.reduce((result, point) => ({
    south: Math.min(result.south, point.latitude),
    west: Math.min(result.west, point.longitude),
    north: Math.max(result.north, point.latitude),
    east: Math.max(result.east, point.longitude),
  }), {
    south: boundsPoints[0].latitude,
    west: boundsPoints[0].longitude,
    north: boundsPoints[0].latitude,
    east: boundsPoints[0].longitude,
  });
  return {
    format: "polyline5",
    encodedPolyline: encodePolyline5(points),
    splits: {
      metric: activitySplits(route.points, 1000),
      imperial: activitySplits(route.points, 1609.344),
    },
    pointCount: points.length,
    bounds,
  };
}

type SocialRoutePoint = { latitude: number; longitude: number };

function simplifySocialRoute(points: SocialRoutePoint[], maxPoints: number): SocialRoutePoint[] {
  if (points.length <= maxPoints) return points;
  let toleranceMeters = 5;
  let simplified = points;
  while (simplified.length > maxPoints && toleranceMeters < 1_000_000) {
    simplified = simplifyRouteWithTolerance(points, toleranceMeters);
    toleranceMeters *= 2;
  }
  if (simplified.length <= maxPoints) return simplified;
  const step = (simplified.length - 1) / (maxPoints - 1);
  return Array.from({ length: maxPoints }, (_, index) => (
    simplified[Math.round(index * step)]
  ));
}

function simplifyRouteWithTolerance(points: SocialRoutePoint[], toleranceMeters: number): SocialRoutePoint[] {
  const keep = new Set([0, points.length - 1]);
  const stack: Array<[number, number]> = [[0, points.length - 1]];
  const toleranceSquared = toleranceMeters * toleranceMeters;
  while (stack.length > 0) {
    const [start, end] = stack.pop()!;
    let farthestIndex = -1;
    let farthestDistance = 0;
    for (let index = start + 1; index < end; index += 1) {
      const distance = routePointSegmentDistanceSquared(points[index], points[start], points[end]);
      if (distance > farthestDistance) {
        farthestDistance = distance;
        farthestIndex = index;
      }
    }
    if (farthestIndex >= 0 && farthestDistance > toleranceSquared) {
      keep.add(farthestIndex);
      stack.push([start, farthestIndex], [farthestIndex, end]);
    }
  }
  return [...keep].sort((left, right) => left - right).map((index) => points[index]);
}

function routePointSegmentDistanceSquared(point: SocialRoutePoint, start: SocialRoutePoint, end: SocialRoutePoint) {
  const latitudeRadians = ((start.latitude + end.latitude) / 2) * Math.PI / 180;
  const metersPerLongitudeDegree = 111_320 * Math.cos(latitudeRadians);
  const x = (point.longitude - start.longitude) * metersPerLongitudeDegree;
  const y = (point.latitude - start.latitude) * 110_540;
  const endX = (end.longitude - start.longitude) * metersPerLongitudeDegree;
  const endY = (end.latitude - start.latitude) * 110_540;
  const lengthSquared = endX * endX + endY * endY;
  const progress = lengthSquared === 0 ? 0 : Math.max(0, Math.min(1, (x * endX + y * endY) / lengthSquared));
  const dx = x - progress * endX;
  const dy = y - progress * endY;
  return dx * dx + dy * dy;
}

function encodePolyline5(points: SocialRoutePoint[]) {
  let previousLatitude = 0;
  let previousLongitude = 0;
  let encoded = "";
  for (const point of points) {
    const latitude = Math.round(point.latitude * 100_000);
    const longitude = Math.round(point.longitude * 100_000);
    encoded += encodePolylineDelta(latitude - previousLatitude);
    encoded += encodePolylineDelta(longitude - previousLongitude);
    previousLatitude = latitude;
    previousLongitude = longitude;
  }
  return encoded;
}

function encodePolylineDelta(delta: number) {
  let value = delta < 0 ? ~(delta << 1) : delta << 1;
  let encoded = "";
  while (value >= 0x20) {
    encoded += String.fromCharCode((0x20 | (value & 0x1f)) + 63);
    value >>= 5;
  }
  return encoded + String.fromCharCode(value + 63);
}

function cheererPayload(user: unknown) {
  const person = user as { id: string; username: string; displayName: string; avatarUrl: string | null } | undefined;
  return {
    id: person?.id ?? "",
    username: person?.username ?? "",
    displayName: person?.displayName ?? "Runner",
    avatarUrl: compactPerson(person ?? { id: "", username: "", displayName: "Runner", avatarUrl: null }).avatarUrl,
  };
}

function commentPayload(comment: any, currentUserId: string, postOwnerId: string) {
  return {
    id: comment.id,
    body: comment.body,
    createdAt: comment.createdAt,
    author: compactPerson(comment.author),
    canDelete: comment.authorId === currentUserId || postOwnerId === currentUserId,
  };
}

async function visiblePost(postId: string, userId: string) {
  const connections = await acceptedConnectionIDs(userId);
  return getPrismaClient().post.findFirst({
    where: {
      id: postId,
      OR: [
        { userId },
        { userId: { in: connections }, visibility: { in: ["connections", "public"] } },
      ],
    },
    select: { id: true, userId: true },
  });
}

function activityEventInclude(_currentUserId: string) {
  return {
    series: { select: { timeZone: true, intervalWeeks: true, weekdays: true, untilDate: true } },
    group: { select: { id: true, name: true, trustPolicy: true, members: { where: { userId: _currentUserId, status: "active" }, select: { userId: true, role: true } } } },
    creator: { select: socialPersonSelect },
    options: { orderBy: { sortOrder: "asc" as const } },
    participants: {
      include: {
        user: { select: { ...socialPersonSelect, activeWorkoutPresence: { select: { expiresAt: true } } } },
        recordedActivity: { select: {
          ...socialPostActivitySelect,
          posts: { where: { deletedAt: null, visibility: { in: ["public", "connections"] as string[] } }, select: { visibility: true, hideRouteEndpoints: true }, take: 1 },
        } },
      },
      orderBy: { joinedAt: "asc" as const },
    },
    invitations: {
      include: {
        sender: { select: socialPersonSelect },
        recipient: { select: socialPersonSelect },
      },
      orderBy: { createdAt: "desc" as const },
    },
  } as const;
}

async function visibleActivityEvent(userId: string, connectionIds: string[], id: string) {
  return getPrismaClient().activityEvent.findFirst({
    where: {
      id,
      OR: [
        { creatorId: userId },
        { creatorId: { in: connectionIds }, visibility: "connections" },
        { participants: { some: { userId } } },
        { invitations: { some: { recipientId: userId, status: { in: ["pending", "accepted", "cancelled"] } } } },
        { group: { members: { some: { userId, status: "active" } } } },
        { group: { trustPolicy: "community", visibility: "public", lifecycle: "active" } },
      ],
    },
    include: activityEventInclude(userId),
  });
}

function activityEventPayload(activity: any, currentUserId: string, { connections: connectionIds, blocked }: SocialAudience, includeParticipants = false, showBrowserGuests = false) {
  // Name visibility applies to the roster and preview. Scheduled attendance totals
  // cover the same occurrence as the anonymous browser counts.
  const visible = (participant: { userId: string | null }) => !participant.userId || !blocked.has(participant.userId);
  const participants = blocked.size ? activity.participants.filter(visible) : activity.participants;
  const counted = activity.kind === "scheduled" ? activity.participants : participants;
  const going = counted.filter((participant: any) => attendingStatuses.includes(participant.status));
  const actual = participants.filter((participant: any) => participant.user && participant.startedAt);
  const roster = participants.filter((participant: any) => participant.user
    ? attendingStatuses.includes(participant.status) || participant.startedAt
    : showBrowserGuests && participant.guestRunner && participant.status === "going");
  const currentParticipant = activity.participants.find((participant: any) => participant.userId === currentUserId);
  const directInvitation = activity.invitations.find((invitation: any) => invitation.recipientId === currentUserId && invitation.status === "pending");
  const participantView = hasActivityEventParticipantView({
    participant: currentParticipant,
    pendingDirectInvitation: Boolean(directInvitation),
    organizer: activity.creatorId === currentUserId,
    activeGroupMember: Boolean(activity.group?.members?.some((member: any) => member.userId === currentUserId)),
  });
  const communityPublicView = activity.group?.trustPolicy === "community" && !participantView;
  const restrictedGroupMemberView = Boolean(activity.group && !participantView);
  const source = activity.creatorId === currentUserId
    ? { kind: "createdByYou", label: "Created by you" }
    : currentParticipant?.status === "going"
      ? { kind: "joined", label: `Joined · From ${activity.creator.displayName}` }
      : directInvitation
        ? { kind: "directInvitation", label: `From ${directInvitation.sender.displayName} · Direct invitation` }
        : activity.group
          ? { kind: "group", label: `From ${activity.group.name} · Your group` }
          : connectionIds.includes(activity.creatorId)
            ? { kind: "connection", label: `From ${activity.creator.displayName} · Your connection` }
            : { kind: "invitation", label: `From ${activity.creator.displayName}` };
  const payload: Record<string, unknown> = {
    id: activity.id,
    kind: activity.kind,
    closedAt: activity.closedAt,
    capabilities: activityEventCapabilities(activity, currentUserId),
    title: activity.title,
    seriesId: activity.seriesId ?? null,
    recurrence: activity.series ? { timeZone: activity.series.timeZone, intervalWeeks: activity.series.intervalWeeks, weekdays: activity.series.weekdays, untilDate: activity.series.untilDate } : null,
    startsAt: activity.startsAt,
    endsAt: activity.endsAt,
    locationName: activity.locationName,
    latitude: communityPublicView || restrictedGroupMemberView ? null : activity.latitude,
    longitude: communityPublicView || restrictedGroupMemberView ? null : activity.longitude,
    ...(eventRouteVisible(includeParticipants, participantView) ? { route: activity.route ?? null } : {}),
    paceNote: activity.note,
    note: activity.note,
    participationMode: activity.participationMode,
    activityPolicy: activity.activityPolicy,
    activityType: activity.activityType,
    visibility: activity.visibility,
    status: activity.status,
    group: activity.group ? { id: activity.group.id, name: activity.group.name } : null,
    creator: compactPerson(activity.creator),
    groups: activity.options,
    options: activity.options,
    source,
    attendeeCount: going.length,
    arrivedCount: going.filter((participant: any) => participant.arrivedAt).length,
    finishedCount: going.filter((participant: any) => participant.finishedAt).length,
    startedCount: actual.length,
    canParticipate: activity.group ? Boolean(activity.group.members?.some((member: any) => member.userId === currentUserId)) : Boolean(activity.creatorId === currentUserId || currentParticipant || directInvitation || connectionIds.includes(activity.creatorId)),
    attendeePreview: communityPublicView ? [] : going.filter((participant: any) => participant.user && visible(participant)).slice(0, 3).map((participant: any) => compactPerson(participant.user)),
    currentUserGoing: currentParticipant?.status === "going",
    currentUserOutcome: currentParticipant?.outcome ?? null,
    currentUserAttendanceMode: currentParticipant?.attendanceMode ?? null,
    currentUserArrivedAt: currentParticipant?.arrivedAt ?? null,
    currentUserFinishedAt: currentParticipant?.finishedAt ?? null,
    currentUserRole: activity.creatorId === currentUserId ? "owner" : currentParticipant?.status === "going" || currentParticipant?.startedAt ? "participant" : "viewer",
    currentUserCanCancel: activity.creatorId === currentUserId || activity.group?.members?.some((member: any) => member.userId === currentUserId && ["owner", "admin"].includes(member.role)) === true,
    compatibility: shareSafeCompatibility(activity.options),
  };
  if (includeParticipants) {
    const goingUserIds = new Set(going.filter(visible).map((participant: any) => participant.userId));
    if (!communityPublicView) payload.participants = roster.map((participant: any) => ({
      person: participant.user ? compactPerson(participant.user) : {
        id: `guest:${participant.id}`, username: "", displayName: participant.guestRunner.name, avatarUrl: null, isGuest: true,
      },
      status: participant.status,
      outcome: participant.outcome,
      attendanceMode: participant.attendanceMode,
      arrivedAt: participant.arrivedAt,
      finishedAt: participant.finishedAt,
      startedAt: participant.startedAt,
      isRecording: Boolean(participant.startedAt && !participant.outcome && participant.user?.activeWorkoutPresence?.expiresAt > new Date()),
    }));
    if (activity.creatorId === currentUserId) {
      payload.invitedUserIds = activity.invitations
        .filter((invitation: any) => invitation.recipientId && !blocked.has(invitation.recipientId) && ["pending", "accepted"].includes(invitation.status))
        .map((invitation: any) => invitation.recipientId);
      payload.pendingInvitations = activity.invitations
        .filter((invitation: any) => invitation.status === "pending" && invitation.recipient && !blocked.has(invitation.recipientId) && !goingUserIds.has(invitation.recipientId))
        .map((invitation: any) => ({ id: invitation.id, recipient: compactPerson(invitation.recipient), createdAt: invitation.createdAt }));
    }
  }
  return payload;
}

function activityEventResultsPayload(activity: any, currentUserId: string, { connections, blocked }: SocialAudience, status = activity.status) {
  const participants = activity.participants.filter((participant: any) => participant.user && participant.startedAt);
  const visible = participants.filter((participant: any) => !blocked.has(participant.userId));
  const canSeeDetails = (participant: any) => participant.userId === currentUserId || connections.includes(participant.userId);
  const visibleRecorded = visible.filter((participant: any) => participant.recordedActivity && canSeeDetails(participant));
  const resolvedCount = participants.filter((participant: any) => participant.outcome).length;
  return {
    activityEventId: activity.id,
    status,
    goingCount: participants.length,
    resolvedCount,
    combinedDistanceMeters: visibleRecorded.reduce((sum: number, participant: any) => sum + (participant.recordedActivity.distanceM ?? 0), 0),
    combinedDurationSeconds: visibleRecorded.reduce((sum: number, participant: any) => sum + (participant.recordedActivity.durationSecs ?? 0), 0),
    participants: visible.map((participant: any) => ({
      person: compactPerson(participant.user),
      outcome: participant.outcome,
      result: participant.recordedActivity && canSeeDetails(participant) ? {
        ...participant.recordedActivity,
        routeBlob: undefined,
        routeMetadata: undefined,
        _count: undefined,
        clientData: undefined,
        posts: undefined,
        // Photos require explicit post sharing, even when connection-visible stats are available.
        ...socialFeedPhotoMetadata(
          participant.userId === currentUserId || participant.recordedActivity.posts.length > 0 ? participant.recordedActivity.photos : [],
          participant.userId === currentUserId || participant.recordedActivity.posts.length > 0 ? participant.recordedActivity._count.photos : 0,
          undefined,
          participant.recordedActivity.clientData,
          participant.recordedActivity.posts[0]
            ? socialRoutePrivacyPolicy(participant.recordedActivity.posts[0]).hideRouteEndpoints
            : participant.userId !== currentUserId,
        ),
      } : null,
    })),
  };
}

async function refreshActivityEventStatuses() {
  await closeExpiredAdhocEvents();
  const prisma = getPrismaClient();
  const now = new Date();
  const graceCutoff = new Date(now.getTime() - activityEventReconciliationWindowMs);
  await prisma.$transaction([
    prisma.activityEvent.updateMany({
      where: { kind: "scheduled", closedAt: null, status: "scheduled", startsAt: { lte: now }, endsAt: { gt: now } },
      data: { status: "active" },
    }),
    prisma.activityEvent.updateMany({
      where: { kind: "scheduled", closedAt: null, status: { in: ["scheduled", "active"] }, endsAt: { lte: now, gt: graceCutoff } },
      data: { status: "reconciling" },
    }),
    prisma.activityEvent.updateMany({
      where: { kind: "scheduled", closedAt: null, status: { in: ["scheduled", "active", "reconciling"] }, endsAt: { lte: graceCutoff } },
      data: { status: "completed" },
    }),
  ]);
}

async function refreshActivityEventStatus(activity: any) {
  if (activity.kind === "adhoc" && !activity.closedAt) return activity.status;
  if (["completed", "cancelled"].includes(activity.status)) return activity.status;
  const now = Date.now();
  const startsAt = new Date(activity.startsAt).getTime();
  const endsAt = new Date(activity.closedAt ?? activity.endsAt).getTime();
  const started = activity.participants.filter((participant: any) => participant.startedAt);
  const allResolved = now >= endsAt && started.length > 0 && started.every((participant: any) => participant.outcome);
  const nextStatus = allResolved || now >= endsAt + activityEventReconciliationWindowMs
    ? "completed"
    : now >= endsAt
      ? "reconciling"
      : now >= startsAt
        ? "active"
        : "scheduled";
  if (nextStatus !== activity.status) {
    const changed = await getPrismaClient().activityEvent.updateMany({ where: { id: activity.id, status: activity.status, closedAt: activity.closedAt }, data: { status: nextStatus } });
    activity.status = changed.count ? nextStatus : (await getPrismaClient().activityEvent.findUniqueOrThrow({ where: { id: activity.id } })).status;
  }
  return activity.status;
}

async function linkRecordedActivity(userId: string, activityEventId: string, activityId: string) {
  const recordedActivity = await getPrismaClient().activity.findFirst({
    where: { userId, deletedAt: null, OR: [{ id: activityId }, { clientActivityId: activityId }] },
    select: { id: true },
  });
  if (!recordedActivity) return null;
  const result = await getPrismaClient().activityEventParticipant.updateMany({
    where: { activityEventId, userId, startedAt: { not: null } },
    data: { recordedActivityId: recordedActivity.id, outcome: "completed", resolvedAt: new Date(), voiceEndedAt: new Date() },
  });
  return result.count ? recordedActivity : null;
}

function shareSafeCompatibility(groups: Array<{ id: string; label: string; distanceMeters: number | null }>) {
  const selected = groups.find((group) => group.distanceMeters != null) ?? groups[0];
  return selected ? { groupId: selected.id, explanation: `${selected.label} is compatible with your available training range.` } : null;
}

function isAcceptableText(text: string) {
  const normalized = text.toLowerCase();
  return !["kill yourself", "racial slur", "sexual violence"].some((term) => normalized.includes(term));
}

function publicWebBaseURL() {
  return (process.env.PUBLIC_WEB_BASE_URL?.trim() || "https://plainstride.ai").replace(/\/$/, "");
}

function seriesError(c: Context<AppEnv>, error: unknown, operation: string) {
  if (error instanceof SeriesError) {
    console.warn("[activitySeries] request rejected", { operation, status: error.status });
    return c.json({ error: error.message }, error.status);
  }
  console.error("[activitySeries] operation failed", { operation, errorType: error instanceof Error ? error.name : "unknown", code: error instanceof Prisma.PrismaClientKnownRequestError ? error.code : undefined });
  return c.json({ error: "The activity series could not be updated. Try again." }, 500);
}

export default router;
