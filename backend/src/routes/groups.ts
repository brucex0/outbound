import { Hono } from "hono";
import { Prisma } from "@prisma/client";
import { createHash, randomBytes } from "node:crypto";
import { z } from "zod";
import { zValidator } from "@hono/zod-validator";
import type { Context } from "hono";
import type { AppEnv } from "../types/hono.js";
import { requireDatabase } from "../services/database.js";
import { getAuthenticatedAppUser } from "../services/currentUser.js";
import { getPrismaClient } from "../services/prisma.js";
import { compactPerson } from "../services/apiAssetURLs.js";
import {
  assertAcceptedConnection,
  assertGroupMember,
  assertNoBlockedPair,
  assertNoBlockedGroupMember,
  groupPayload,
  groupInvitationPreview,
  groupWeekInterval,
  createGroup,
  GroupDomainError,
  GROUP_MEMBER_LIMIT_MAXIMUM,
  configuredGroupMemberLimit,
  ensureCurrentWeek,
  refreshWeekState,
  reconcileActivityToGroups,
  transferGroupOwnership,
  validTimeZone,
} from "../services/groups.js";

import { lockedGroup } from "../services/groupLock.js";
import { assertInvitationEligibility, notifyMembershipReview, membershipTransaction, requestCommunityMembership } from "../services/groupMembership.js";

import { saveGroupImage, signedGroupImage } from "../services/groupImageStorage.js";

import { createCommunityShare, communitySharePreview } from "../services/communitySharing.js";

const router = new Hono<AppEnv>();

const focusMode = z.enum(["theme", "personal_targets", "shared_target", "none"]);
const themeKey = z.enum([
  "build_consistency",
  "one_small_step",
  "keep_the_rhythm",
  "move_for_your_mood",
  "recover_and_recharge",
  "do_something_together",
  "explore_somewhere_new",
  "try_something_different",
  "celebrate_every_effort",
  "custom",
]);
const presetType = z.enum(["encouragement", "celebration", "support"]);
const createSchema = z.object({
  template: z.enum(["motivation", "activities"]).default("motivation"),
  name: z.string().trim().max(80).nullable().optional(),
  description: z.string().trim().max(500).nullable().optional(),
  city: z.string().trim().max(120).nullable().optional(),
  activityInterests: z.array(z.enum(["running", "walking", "hiking", "cycling", "swimming", "strength", "mixed"])).max(12).default([]),
  memberUserIds: z.array(z.string().min(1)).max(GROUP_MEMBER_LIMIT_MAXIMUM - 1).default([]),
  timeZone: z.string().trim().max(100).optional(),
  resetWeekday: z.number().int().min(1).max(7).optional(),
  idempotencyKey: z.string().trim().min(8).max(128).optional(),
});
const focusSchema = z.object({
  mode: focusMode,
  sharedTarget: z.number().int().min(1).max(100).nullable().optional(),
  themeKey: themeKey.nullable().optional(),
  customThemeTitle: z.string().trim().min(1).max(50).nullable().optional(),
  customThemeNote: z.string().trim().max(120).nullable().optional(),
  apply: z.enum(["now", "next_week"]).default("now"),
}).superRefine((input, context) => {
  if (input.mode === "theme" && !input.themeKey) {
    context.addIssue({ code: z.ZodIssueCode.custom, path: ["themeKey"], message: "A weekly theme is required." });
  }
  if (input.themeKey && input.mode !== "theme") {
    context.addIssue({ code: z.ZodIssueCode.custom, path: ["themeKey"], message: "Themes require theme focus mode." });
  }
  if (input.themeKey === "custom" && !input.customThemeTitle) {
    context.addIssue({ code: z.ZodIssueCode.custom, path: ["customThemeTitle"], message: "A custom theme needs a title." });
  }
});
const commitmentSchema = z.object({ targetCount: z.number().int().min(1).max(100).nullable().optional(), skipped: z.boolean().default(false), clear: z.boolean().default(false) });
const inviteSchema = z.object({ recipientUserIds: z.array(z.string().min(1)).min(1).max(GROUP_MEMBER_LIMIT_MAXIMUM - 1), idempotencyKey: z.string().min(1).max(128).optional() });
const renameSchema = z.object({
  name: z.string().trim().min(1).max(80).optional(),
  description: z.string().trim().max(500).nullable().optional(),
  city: z.string().trim().max(120).nullable().optional(),
  activityInterests: z.array(z.string().trim().min(1).max(30)).max(12).optional(),
  visibility: z.enum(["private", "unlisted", "public"]).optional(),
  joinPolicy: z.enum(["invite_only", "request", "open"]).optional(),
  memberInviteApprovalRequired: z.boolean().optional(),
  memberInvitesAllowed: z.boolean().optional(),
  weeklyThemeEnabled: z.boolean().optional(),
  workoutContributionsEnabled: z.boolean().optional(),
  presetCheersEnabled: z.boolean().optional(),
  noticesEnabled: z.boolean().optional(),
  scheduledActivitiesEnabled: z.boolean().optional(),
  memberActivityCreation: z.boolean().optional(),
});
const calendarSchema = z.object({ resetWeekday: z.number().int().min(1).max(7), timeZone: z.string().trim().max(100), apply: z.enum(["now", "next_week"]).default("next_week") });
const transferSchema = z.object({ recipientUserId: z.string().min(1) });
const noticeSchema = z.object({ title: z.string().trim().max(120).nullable().optional(), body: z.string().trim().min(1).max(1000), activityEventId: z.string().min(1).nullable().optional(), pinned: z.boolean().default(false) });
const roleSchema = z.object({ role: z.enum(["admin", "member"]) });

router.get("/", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const prisma = getPrismaClient();
  const scope = c.req.query("scope") ?? "mine";
  const query = c.req.query("query")?.trim();
  const city = c.req.query("city")?.trim();
  const cursor = c.req.query("cursor");
  const take = 20;
  const blocked = await prisma.socialBlock.findMany({ where: { OR: [{ blockerId: user.id }, { blockedId: user.id }] }, select: { blockerId: true, blockedId: true } });
  const blockedUserIds = blocked.map((item) => item.blockerId === user.id ? item.blockedId : item.blockerId);
  const where = scope === "discover"
    ? { trustPolicy: "community", visibility: "public", lifecycle: "active", ...(blockedUserIds.length ? { members: { none: { status: "active", userId: { in: blockedUserIds } } } } : {}), ...(city ? { city: { contains: city, mode: "insensitive" as const } } : {}), ...(query ? { normalizedName: { contains: normalizeSearchName(query) } } : {}) }
    : { lifecycle: "active", members: { some: { userId: user.id, status: "active" }, ...(blockedUserIds.length ? { none: { status: "active", userId: { in: blockedUserIds } } } : {}) } };
  const rows = await prisma.socialGroup.findMany({ where, include: { owner: { select: { id: true, displayName: true, avatarUrl: true } }, members: { where: { status: "active" }, select: { userId: true, role: true } } }, orderBy: [{ featured: "desc" }, { updatedAt: "desc" }, { id: "asc" }], ...(cursor ? { skip: 1, cursor: { id: cursor } } : {}), take: take + 1 });
  const page = rows.slice(0, take);
  const groupIds = page.map((socialGroup) => socialGroup.id);
  const managedIds = page.filter((group) => group.members.some((member) => member.userId === user.id && ["owner", "admin"].includes(member.role))).map((group) => group.id);
  const requestCounts = managedIds.length ? await prisma.groupJoinRequest.groupBy({ by: ["groupId"], where: { groupId: { in: managedIds }, status: "pending" }, _count: { _all: true } }) : [];
  const pendingRequestsByGroup = new Map(requestCounts.map((row) => [row.groupId, row._count._all]));
  let latestNotices: { id: string; groupId: string }[] = [];
  let noticeReads: { groupId: string; lastSeenNoticeId: string | null }[] = [];
  if (scope !== "discover" && groupIds.length > 0) {
    [latestNotices, noticeReads] = await Promise.all([
        prisma.groupNotice.findMany({
          where: { groupId: { in: groupIds }, deletedAt: null },
          orderBy: { publishedAt: "desc" },
          distinct: ["groupId"],
          select: { id: true, groupId: true },
        }),
        prisma.groupNoticeRead.findMany({
          where: { groupId: { in: groupIds }, userId: user.id },
          select: { groupId: true, lastSeenNoticeId: true },
        }),
      ]);
  }
  const latestNoticeByGroup = new Map(latestNotices.map((notice) => [notice.groupId, notice.id]));
  const lastSeenNoticeByGroup = new Map(noticeReads.map((read) => [read.groupId, read.lastSeenNoticeId]));
  const visibleGroups = page.map((socialGroup) => ({
    id: socialGroup.id,
    name: socialGroup.name,
    normalizedName: socialGroup.normalizedName,
    description: socialGroup.description,
    city: socialGroup.city,
    activityInterests: socialGroup.activityInterests ?? [],
    trustPolicy: socialGroup.trustPolicy,
    groupType: socialGroup.trustPolicy === "community" ? "community" : "private",
    visibility: socialGroup.visibility,
    joinPolicy: socialGroup.trustPolicy === "community" && socialGroup.joinPolicy === "invite_only" ? "request" : socialGroup.joinPolicy,
    memberInviteApprovalRequired: socialGroup.trustPolicy === "community" ? socialGroup.joinPolicy !== "open" : socialGroup.memberInviteApprovalRequired,
    memberInvitesAllowed: socialGroup.memberInvitesAllowed,
    pendingRequestCount: pendingRequestsByGroup.get(socialGroup.id) ?? 0,
    lifecycle: socialGroup.lifecycle,
    featured: socialGroup.featured,
    organizationVerificationState: socialGroup.organizationVerificationState,
    memberCount: socialGroup.members.length,
    unreadNoticeCount: latestNoticeByGroup.has(socialGroup.id)
      && latestNoticeByGroup.get(socialGroup.id) !== lastSeenNoticeByGroup.get(socialGroup.id)
      ? 1
      : 0,
    membershipRole: socialGroup.members.find((member) => member.userId === user.id)?.role ?? null,
    canInvite: socialGroup.lifecycle !== "archived" && socialGroup.members.some((member) => member.userId === user.id && (member.role !== "member" || socialGroup.memberInvitesAllowed)),
    owner: socialGroup.owner ? compactPerson(socialGroup.owner) : null,
    contextLabel: socialGroup.city ?? socialGroup.owner?.displayName ?? null,
    canJoin: socialGroup.trustPolicy === "community" && !socialGroup.members.some((member) => member.userId === user.id),
  }));
  const groupsWithImages = await Promise.all(visibleGroups.map(async group => ({ ...group, imageUrl: await signedGroupImage(group.id, page.find(row => row.id === group.id)?.imageStorageKey) })));
  return c.json({
    groups: groupsWithImages,
    nextCursor: rows.length > take ? page.at(-1)?.id ?? null : null,
    scope,
    policy: { memberLimit: configuredGroupMemberLimit() },
  });
});

router.post("/", zValidator("json", createSchema), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  try {
    const input = c.req.valid("json");
    const groupId = await createGroup(user.id, { ...input, name: input.name ?? undefined, locale: c.get("locale"), idempotencyKey: input.idempotencyKey ?? c.req.header("Idempotency-Key") });
    const socialGroup = await groupPayload(groupId, user.id);
    const created = await getPrismaClient().socialGroup.findUniqueOrThrow({ where: { id: groupId }, include: { invitations: { where: { status: "pending" }, select: { id: true, recipientId: true } } } });
    for (const invitation of created.invitations) await notify(invitation.recipientId, user.id, "groupInvitation", invitation.id, `${user.displayName} invited you to ${created.name}.`, groupId, false);
    return c.json(socialGroup, 201);
  } catch (error) {
    return groupError(c, error);
  }
});

// Dedicated capability: older servers cannot silently ignore setup policy.
router.post("/setup", zValidator("json", createSchema.omit({ template: true }).extend({
  name: z.string().trim().min(1).max(80), visibility: z.enum(["public", "unlisted"]), joinPolicy: z.enum(["open", "request"]),
})), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const input = c.req.valid("json");
  const id = await createGroup(user.id, { ...input, template: "activities", locale: c.get("locale"), idempotencyKey: input.idempotencyKey ?? c.req.header("Idempotency-Key") });
  const created = await getPrismaClient().socialGroup.findUniqueOrThrow({ where: { id }, include: { invitations: { where: { status: "pending" } } } });
  for (const invitation of created.invitations) await notify(invitation.recipientId, user.id, "groupInvitation", invitation.id, `${user.displayName} invited you to ${created.name}.`, id, false);
  return c.json(await groupPayload(id, user.id), 201);
});
router.patch("/:id/image", zValidator("json", z.object({ base64: z.string().min(1).max(3000000), contentType: z.enum(["image/jpeg", "image/png"]) })), async c => {
  const user = await requireGroupUser(c); if (user instanceof Response) return user;
  const member = await assertGroupMember(c.req.param("id"), user.id);
  if (!member || !["owner", "admin"].includes(member.role) || member.group.lifecycle !== "active") return c.json({ error: "Group management access is required." }, 403);
  const input = c.req.valid("json"); const bytes = Buffer.from(input.base64, "base64");
  if (!bytes.length || bytes.length > 2 * 1024 * 1024 || bytes.toString("base64").replace(/=+$/, "") !== input.base64.replace(/=+$/, "")) return c.json({ error: "Image data is invalid." }, 400);
  const imageStorageKey = await saveGroupImage(member.groupId, bytes);
  await getPrismaClient().socialGroup.update({ where: { id: member.groupId }, data: { imageStorageKey } });
  return c.json(await groupPayload(member.groupId, user.id));
});
router.post("/:id/share-links", async c => {
  c.header("Cache-Control", "no-store");
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const token = await createCommunityShare(c.req.param("id"), user.id);
  return c.json({ url: `https://plainstride.ai/invite/community/${token}`, preview: await communitySharePreview(token) }, 201);
});

router.get("/:id", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  try {
    const group = await getPrismaClient().socialGroup.findUnique({ where: { id: c.req.param("id") }, select: { trustPolicy: true, visibility: true, lifecycle: true, joinPolicy: true } });
    if (!group || group.lifecycle === "archived") return c.json({ error: "Group not found." }, 404);
    const member = await getPrismaClient().groupMember.findUnique({ where: { groupId_userId: { groupId: c.req.param("id"), userId: user.id } }, select: { status: true } });
    if (member?.status !== "active") {
      const invitationId = c.req.query("invitationId");
      const preview = await groupInvitationPreview(c.req.param("id"), user.id, invitationId);
      if (preview) return c.json(preview);
      if (invitationId || group.trustPolicy === "trusted_private" || group.visibility === "unlisted") {
        console.warn("[socialGroup] detail unavailable", { operation: "load invitation preview", status: 404 });
        return c.json({ error: "This Group invitation is unavailable.", code: "invitation_unavailable" }, 404);
      }
    }
    await assertNoBlockedGroupMember(c.req.param("id"), user.id);
    const payload = await groupPayload(c.req.param("id"), user.id, true);
    return payload ? c.json(payload) : c.json({ error: "Group not found." }, 404);
  } catch (error) {
    return groupError(c, error);
  }
});

router.patch("/:id", zValidator("json", renameSchema), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  const socialGroup = await getPrismaClient().socialGroup.findFirst({ where: { id: c.req.param("id"), lifecycle: { not: "archived" } } });
  if (!socialGroup) return c.json({ error: "Group not found." }, 404);
  const input = c.req.valid("json");
  const member = await getPrismaClient().groupMember.findUnique({ where: { groupId_userId: { groupId: socialGroup.id, userId: user.id } }, select: { role: true } });
  if (!member || !["owner", "admin"].includes(member.role)) return c.json({ error: "Group management access is required." }, 403);
  if (input.visibility || input.joinPolicy || input.memberInviteApprovalRequired !== undefined || input.memberInvitesAllowed !== undefined || input.weeklyThemeEnabled !== undefined || input.workoutContributionsEnabled !== undefined || input.presetCheersEnabled !== undefined || input.memberActivityCreation !== undefined) {
    if (member.role !== "owner") return c.json({ error: "Only the owner can change Group policy." }, 403);
    const visibility = input.visibility ?? socialGroup.visibility;
    const joinPolicy = input.joinPolicy ?? socialGroup.joinPolicy;
    if (socialGroup.trustPolicy === "trusted_private" && (visibility !== "private" || joinPolicy !== "invite_only")) return c.json({ error: "Private Groups must remain private and invitation-only." }, 422);
    if (socialGroup.trustPolicy === "community" && visibility === "private") return c.json({ error: "Community Groups cannot be private." }, 422);
    if (socialGroup.trustPolicy === "community" && joinPolicy === "invite_only" && input.joinPolicy === "invite_only") return c.json({ error: "Community Groups must allow joining." }, 422);
    if (socialGroup.trustPolicy === "community" && (input.weeklyThemeEnabled || input.workoutContributionsEnabled)) return c.json({ error: "Community Groups cannot enable private motivation capabilities." }, 422);
  }
  const name = input.name;
  await getPrismaClient().socialGroup.update({ where: { id: socialGroup.id }, data: { ...(name ? { name, normalizedName: normalizeSearchName(name) } : {}), ...(input.description !== undefined ? { description: input.description } : {}), ...(input.city !== undefined ? { city: input.city } : {}), ...(input.activityInterests ? { activityInterests: input.activityInterests } : {}), ...(input.visibility ? { visibility: input.visibility } : {}), ...(input.joinPolicy ? { joinPolicy: input.joinPolicy } : {}), ...(input.memberInviteApprovalRequired !== undefined ? { memberInviteApprovalRequired: input.memberInviteApprovalRequired } : {}), ...(input.memberInvitesAllowed !== undefined ? { memberInvitesAllowed: input.memberInvitesAllowed } : {}), ...(input.weeklyThemeEnabled !== undefined ? { weeklyThemeEnabled: input.weeklyThemeEnabled } : {}), ...(input.workoutContributionsEnabled !== undefined ? { workoutContributionsEnabled: input.workoutContributionsEnabled } : {}), ...(input.presetCheersEnabled !== undefined ? { presetCheersEnabled: input.presetCheersEnabled } : {}), ...(input.noticesEnabled !== undefined ? { noticesEnabled: input.noticesEnabled } : {}), ...(input.scheduledActivitiesEnabled !== undefined ? { scheduledActivitiesEnabled: input.scheduledActivitiesEnabled } : {}), ...(input.memberActivityCreation !== undefined ? { memberActivityCreation: input.memberActivityCreation } : {}) } });
  return c.json(await groupPayload(socialGroup.id, user.id, true));
});

router.post("/:id/join-requests", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const result = await requestCommunityMembership(c.req.param("id"), user, c.req.header("Idempotency-Key"));
  if (result.request) {
    return c.json({ request: result.request, group: await groupPayload(result.groupId, user.id, true) }, 201);
  }
  return c.json(await groupPayload(result.groupId, user.id, true), 201);
});

router.delete("/:id/join-requests", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const prisma = getPrismaClient();
  const group = await membershipTransaction(async (tx) => {
    const group = await lockedGroup(tx, c.req.param("id"));
    const request = await tx.groupJoinRequest.findUnique({ where: { groupId_requesterId: { groupId: group.id, requesterId: user.id } } });
    if (!request) throw new GroupDomainError("request_unavailable", "This request is unavailable.");
    if (request.status === "pending") {
      await tx.groupJoinRequest.update({ where: { id: request.id }, data: { status: "cancelled", decisionAt: new Date() } });
      if (request.sourceInvitationId) await tx.groupInvitation.updateMany({ where: { id: request.sourceInvitationId, status: "awaiting_approval" }, data: { status: "declined", declinedAt: new Date() } });
      await tx.socialNotification.deleteMany({ where: { type: "groupJoinRequest", objectId: group.id, actorId: user.id } });
    }
    return group;
  });
  return c.json({ status: "cancelled", group: group.trustPolicy === "community" ? await groupPayload(group.id, user.id, true) : null });
});

router.get("/:id/join-requests", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const member = await assertGroupMember(c.req.param("id"), user.id);
  if (!member || !["owner", "admin"].includes(member.role)) return c.json({ error: "Group management access is required." }, 403);
  const requests = await getPrismaClient().groupJoinRequest.findMany({ where: { groupId: c.req.param("id"), status: "pending" }, include: { requester: { select: { id: true, displayName: true, avatarUrl: true } } }, orderBy: { createdAt: "asc" } });
  return c.json({ requests: requests.map((request) => ({ ...request, requester: compactPerson(request.requester) })) });
});

router.post("/:id/join-requests/:requestId/:decision", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  const decision = c.req.param("decision");
  if (!["approve", "deny"].includes(decision)) return c.json({ error: "Unsupported decision." }, 400);
  const prisma = getPrismaClient();
  const request = await membershipTransaction(async (tx) => {
    const member = await tx.groupMember.findUnique({ where: { groupId_userId: { groupId: c.req.param("id"), userId: user.id } } });
    if (member?.status !== "active" || !["owner", "admin"].includes(member.role)) throw new GroupDomainError("not_a_member", "Group management access is required.");
    const group = await tx.socialGroup.findUniqueOrThrow({ where: { id: c.req.param("id") } });
    if (group.lifecycle === "archived") throw new GroupDomainError("archived", "Archived Groups cannot admit members.");
    await lockedGroup(tx, group.id);
    const request = await tx.groupJoinRequest.findFirst({ where: { id: c.req.param("requestId"), groupId: group.id }, include: { requester: true, sourceInvitation: true } });
    if (!request) throw new GroupDomainError("request_unavailable", "Join request not found.");
    if (request.status === (decision === "approve" ? "approved" : "denied")) return request;
    if (request.status !== "pending") throw new GroupDomainError("request_unavailable", "This request has already been resolved.");
    if (decision === "approve") {
      if (request.sourceInvitation) {
        if (request.sourceInvitation.status !== "awaiting_approval") throw new GroupDomainError("invitation_unavailable", "This invitation is unavailable.");
        await assertInvitationEligibility(group.id, request.sourceInvitation.senderId, request.requesterId, tx);
      } else {
        // Direct requests are community-only and remain block-aware at decision time.
        if (group.trustPolicy !== "community") throw new GroupDomainError("request_unavailable", "This request is unavailable.");
        const members = await tx.groupMember.findMany({ where: { groupId: group.id, status: "active" }, select: { userId: true } });
        const block = await tx.socialBlock.findFirst({ where: { OR: members.flatMap((m) => [{ blockerId: request.requesterId, blockedId: m.userId }, { blockerId: m.userId, blockedId: request.requesterId }]) }, select: { id: true } });
        if (block) throw new GroupDomainError("blocked", "This request is unavailable.");
      }
      const existing = await tx.groupMember.findUnique({ where: { groupId_userId: { groupId: group.id, userId: request.requesterId } } });
      if (existing?.status !== "active") {
        const count = await tx.groupMember.count({ where: { groupId: group.id, status: "active" } });
        if (count >= group.memberLimit) throw new GroupDomainError("capacity", "This Group is full.");
        await tx.groupMember.upsert({ where: { groupId_userId: { groupId: group.id, userId: request.requesterId } }, create: { groupId: group.id, userId: request.requesterId, role: "member", status: "active", displayNameSnapshot: request.requester.displayName, avatarUrlSnapshot: request.requester.avatarUrl }, update: { role: "member", status: "active", joinedAt: new Date(), removedAt: null, displayNameSnapshot: request.requester.displayName, avatarUrlSnapshot: request.requester.avatarUrl } });
      }
      await tx.socialGroup.update({ where: { id: group.id }, data: { lifecycle: "active" } });
    }
    await tx.groupJoinRequest.update({ where: { id: request.id }, data: { status: decision === "approve" ? "approved" : "denied", reviewerId: user.id, decisionAt: new Date() } });
    if (request.sourceInvitationId) await tx.groupInvitation.update({ where: { id: request.sourceInvitationId }, data: { status: decision === "approve" ? "accepted" : "declined", ...(decision === "deny" ? { declinedAt: new Date() } : {}) } });
    return request;
  });
  await prisma.socialNotification.deleteMany({ where: { type: "groupJoinRequest", objectId: request.groupId, actorId: request.requesterId } });
  await notify(request.requesterId, user.id, decision === "approve" ? "groupJoinRequestApproved" : "groupJoinRequestDenied", request.groupId, decision === "approve" ? "Your Group membership request was approved." : "Your Group membership request was declined.", request.groupId, false, request.id);
  return c.json({ status: decision === "approve" ? "approved" : "denied", group: await groupPayload(request.groupId, user.id, true) });
});

router.post("/:id/invitations", zValidator("json", inviteSchema), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const prisma = getPrismaClient();
  await assertGroupMember(c.req.param("id"), user.id);
  const now = new Date();
  await prisma.groupInvitation.updateMany({ where: { groupId: c.req.param("id"), status: "pending", expiresAt: { lte: now } }, data: { status: "expired" } });
  const currentMember = await prisma.groupMember.findUnique({ where: { groupId_userId: { groupId: c.req.param("id"), userId: user.id } }, select: { role: true, status: true } });
  if (!currentMember || currentMember.status !== "active") return c.json({ error: "Group management access is required." }, 403);
  const socialGroup = await prisma.socialGroup.findFirst({ where: { id: c.req.param("id"), lifecycle: { not: "archived" } }, include: { members: { where: { status: "active" } }, invitations: { where: { status: { in: ["pending", "awaiting_approval"] } } } } });
  if (!socialGroup) return c.json({ error: "Group not found." }, 404);
  if (currentMember.role === "member" && !socialGroup.memberInvitesAllowed) return c.json({ error: "Member invitations are disabled." }, 403);
  const ids = [...new Set(c.req.valid("json").recipientUserIds.filter((id) => id !== user.id))];
  const newRecipientIDs = ids.filter((id) => !socialGroup.members.some((member) => member.userId === id) && !socialGroup.invitations.some((invitation) => invitation.recipientId === id));
  if (socialGroup.members.length + socialGroup.invitations.length + newRecipientIDs.length > socialGroup.memberLimit) return c.json({ error: "Those invitations would exceed this Group’s current capacity." }, 409);
  const results = [];
  for (const recipientId of ids) {
    try {
      await assertInvitationEligibility(socialGroup.id, user.id, recipientId, prisma, currentMember.role === "member");
    } catch (error) {
      if (!(error instanceof GroupDomainError)) throw error;
      console.warn("[socialGroup] invitation recipient rejected", { operation: "invite group member", code: error.code });
      results.push({ recipientUserId: recipientId, status: error.code }); continue;
    }
    const existingMember = socialGroup.members.some((member) => member.userId === recipientId);
    const existing = socialGroup.invitations.find((invitation) => invitation.recipientId === recipientId);
    if (existingMember) { results.push({ recipientUserId: recipientId, status: "already_member" }); continue; }
    if (existing) { results.push({ recipientUserId: recipientId, status: "already_pending", id: existing.id }); continue; }
    const prior = await prisma.groupInvitation.findUnique({ where: { groupId_recipientId: { groupId: socialGroup.id, recipientId } } });
    const invitation = prior
      ? await prisma.groupInvitation.update({ where: { id: prior.id }, data: { senderId: user.id, status: "pending", approvalRequired: currentMember.role === "member" && (socialGroup.trustPolicy === "community" ? socialGroup.joinPolicy !== "open" : socialGroup.memberInviteApprovalRequired), idempotencyKey: c.req.valid("json").idempotencyKey ? `${c.req.valid("json").idempotencyKey}:${recipientId}` : crypto.randomUUID(), expiresAt: new Date(Date.now() + 7 * 86400000), acceptedAt: null, declinedAt: null, cancelledAt: null } })
      : await prisma.groupInvitation.create({ data: { groupId: socialGroup.id, senderId: user.id, recipientId, approvalRequired: currentMember.role === "member" && (socialGroup.trustPolicy === "community" ? socialGroup.joinPolicy !== "open" : socialGroup.memberInviteApprovalRequired), idempotencyKey: c.req.valid("json").idempotencyKey ? `${c.req.valid("json").idempotencyKey}:${recipientId}` : crypto.randomUUID(), expiresAt: new Date(Date.now() + 7 * 86400000) } });
    await prisma.groupJoinRequest.updateMany({ where: { groupId: socialGroup.id, requesterId: recipientId, status: "pending" }, data: { status: "cancelled", decisionAt: now } });
    await notify(recipientId, user.id, "groupInvitation", invitation.id, `${user.displayName} invited you to ${socialGroup.name}.`, socialGroup.id, false);
    results.push({ recipientUserId: recipientId, status: "sent", id: invitation.id });
  }
  return c.json({ invitations: results, group: await groupPayload(socialGroup.id, user.id, true) }, 201);
});

router.get("/invitations/inbox", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const prisma = getPrismaClient();
  const now = new Date();
  await prisma.groupInvitation.updateMany({ where: { recipientId: user.id, status: "pending", expiresAt: { lte: now } }, data: { status: "expired" } });
  const candidates = await prisma.groupInvitation.findMany({ where: { recipientId: user.id, OR: [{ status: "pending", OR: [{ expiresAt: null }, { expiresAt: { gt: now } }] }, { status: "awaiting_approval" }] }, include: { group: { select: { id: true, name: true, trustPolicy: true } }, sender: { select: { id: true, displayName: true, avatarUrl: true } } }, orderBy: { createdAt: "desc" } });
  const invitations = [];
  for (const invitation of candidates) {
    try {
      await assertInvitationEligibility(invitation.groupId, invitation.senderId, user.id);
      invitations.push({ ...invitation, sender: compactPerson(invitation.sender) });
    } catch (error) {
      if (!(error instanceof GroupDomainError)) throw error;
      // Ineligible invitations are deliberately hidden; unexpected database errors propagate.
      console.info("[socialGroup] invitation hidden", { operation: "load invitation inbox", code: error.code });
    }
  }
  return c.json({ invitations });
});

router.post("/invitations/:invitationId/accept", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const prisma = getPrismaClient();
  const result = await membershipTransaction(async (tx) => {
    const invitation = await tx.groupInvitation.findFirst({ where: { id: c.req.param("invitationId"), recipientId: user.id } });
    if (!invitation) throw new GroupDomainError("invitation_unavailable", "Group invitation not found.");
    const group = await lockedGroup(tx, invitation.groupId);
    const existing = await tx.groupMember.findUnique({ where: { groupId_userId: { groupId: group.id, userId: user.id } } });
    if (existing?.status === "active") {
      const members = await tx.groupMember.findMany({ where: { groupId: group.id, status: "active" }, select: { userId: true } });
      const block = await tx.socialBlock.findFirst({ where: { OR: members.flatMap((m) => [{ blockerId: user.id, blockedId: m.userId }, { blockerId: m.userId, blockedId: user.id }]) }, select: { id: true } });
      if (block) throw new GroupDomainError("blocked", "This Group is unavailable.");
      return { group, pending: false, requestId: null };
    }
    await assertInvitationEligibility(invitation.groupId, invitation.senderId, user.id, tx);
    if (invitation.status === "awaiting_approval") {
      const request = await tx.groupJoinRequest.findFirst({ where: { sourceInvitationId: invitation.id, status: "pending" } });
      if (!request) throw new GroupDomainError("invitation_unavailable", "This membership request is unavailable.");
      return { group, pending: true, requestId: request.id };
    }
    if (invitation.status !== "pending" || (invitation.expiresAt && invitation.expiresAt <= new Date())) throw new GroupDomainError("invitation_unavailable", "This Group invitation is no longer active.");
    const count = await tx.groupMember.count({ where: { groupId: group.id, status: "active" } });
    if (count >= group.memberLimit) throw new GroupDomainError("capacity", "This Group is full.");
    await tx.groupInvitation.update({ where: { id: invitation.id }, data: { status: invitation.approvalRequired ? "awaiting_approval" : "accepted", acceptedAt: new Date() } });
    if (invitation.approvalRequired) {
      const request = await tx.groupJoinRequest.upsert({ where: { groupId_requesterId: { groupId: group.id, requesterId: user.id } }, create: { groupId: group.id, requesterId: user.id, sourceInvitationId: invitation.id }, update: { sourceInvitationId: invitation.id, status: "pending", reviewerId: null, decisionAt: null, createdAt: new Date() } });
      return { group, pending: true, requestId: request.id };
    }
    await tx.groupJoinRequest.updateMany({ where: { groupId: group.id, requesterId: user.id, status: "pending" }, data: { status: "approved", decisionAt: new Date() } });
    await tx.groupMember.upsert({ where: { groupId_userId: { groupId: group.id, userId: user.id } }, create: { groupId: group.id, userId: user.id, role: "member", status: "active", displayNameSnapshot: user.displayName, avatarUrlSnapshot: user.avatarUrl }, update: { role: "member", status: "active", joinedAt: new Date(), removedAt: null, displayNameSnapshot: user.displayName, avatarUrlSnapshot: user.avatarUrl } });
    await tx.socialGroup.update({ where: { id: group.id }, data: { lifecycle: "active" } });
    return { group, pending: false, requestId: null };
  });
  await prisma.socialNotification.deleteMany({ where: { recipientId: user.id, type: "groupInvitation", objectId: c.req.param("invitationId") } });
  if (result.pending) {
    await notifyMembershipReview(result.group.id, user.id, result.requestId!);
    return c.json(await groupInvitationPreview(result.group.id, user.id, c.req.param("invitationId")));
  }
  if (result.group.ownerId) await notify(result.group.ownerId, user.id, "groupInvitationAccepted", result.group.id, `${user.displayName} joined ${result.group.name}.`, result.group.id, false);
  return c.json(await groupPayload(result.group.id, user.id, true));
});

router.post("/invitations/:invitationId/decline", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const prisma = getPrismaClient();
  await membershipTransaction(async (tx) => {
    const invitation = await tx.groupInvitation.findFirst({ where: { id: c.req.param("invitationId"), recipientId: user.id } });
    if (!invitation) throw new GroupDomainError("invitation_unavailable", "This invitation is unavailable.");
    await lockedGroup(tx, invitation.groupId);
    if (["declined", "cancelled", "expired"].includes(invitation.status)) return;
    if (!["pending", "awaiting_approval"].includes(invitation.status)) throw new GroupDomainError("invitation_unavailable", "This invitation has already been resolved.");
    await tx.groupInvitation.update({ where: { id: invitation.id }, data: { status: "declined", declinedAt: new Date() } });
    await tx.groupJoinRequest.updateMany({ where: { sourceInvitationId: invitation.id, status: "pending" }, data: { status: "cancelled", decisionAt: new Date() } });
    await tx.socialNotification.deleteMany({ where: { OR: [{ recipientId: user.id, type: "groupInvitation", objectId: invitation.id }, { type: "groupJoinRequest", objectId: invitation.groupId, actorId: user.id }] } });
  });
  return c.json({ status: "declined" });
});

router.post("/:id/invitations/:invitationId/cancel", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  const prisma = getPrismaClient();
  await membershipTransaction(async (tx) => {
    const group = await lockedGroup(tx, c.req.param("id"));
    if (group.lifecycle === "archived") throw new GroupDomainError("archived", "This Group is archived.");
    const member = await tx.groupMember.findUnique({ where: { groupId_userId: { groupId: group.id, userId: user.id } } });
    if (member?.status !== "active") throw new GroupDomainError("not_a_member", "Group membership is required.");
    const invitation = await tx.groupInvitation.findFirst({ where: { id: c.req.param("invitationId"), groupId: group.id } });
    if (!invitation || (member.role === "member" && invitation.senderId !== user.id)) throw new GroupDomainError("invitation_unavailable", "This invitation is unavailable.");
    if (invitation.status === "cancelled") return;
    if (!["pending", "awaiting_approval"].includes(invitation.status)) throw new GroupDomainError("invitation_unavailable", "This invitation has already been resolved.");
    await tx.groupInvitation.update({ where: { id: invitation.id }, data: { status: "cancelled", cancelledAt: new Date() } });
    await tx.groupJoinRequest.updateMany({ where: { sourceInvitationId: invitation.id, status: "pending" }, data: { status: "cancelled", decisionAt: new Date() } });
    await tx.socialNotification.deleteMany({ where: { OR: [{ type: "groupInvitation", objectId: invitation.id }, { type: "groupJoinRequest", objectId: group.id, actorId: invitation.recipientId }] } });
  });
  return c.json({ status: "cancelled", group: await groupPayload(c.req.param("id"), user.id, true) });
});

router.post("/:id/focus", zValidator("json", focusSchema), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  const input = c.req.valid("json");
  const socialGroup = await getPrismaClient().socialGroup.findFirst({ where: { id: c.req.param("id"), lifecycle: { not: "archived" } } });
  const member = await getPrismaClient().groupMember.findUnique({ where: { groupId_userId: { groupId: c.req.param("id"), userId: user.id } }, select: { role: true, status: true } });
  if (!socialGroup || !member || member.status !== "active" || member.role !== "owner") return c.json({ error: "Owner access is required." }, 403);
  if (!socialGroup.weeklyThemeEnabled) return c.json({ error: "Weekly Themes are not enabled for this Group." }, 422);
  if (input.mode === "shared_target" && !input.sharedTarget) return c.json({ error: "A shared target is required." }, 422);
  const defaultTheme = input.themeKey === undefined ? {} : {
    defaultThemeKey: input.themeKey,
    defaultThemeTitle: input.themeKey === "custom" ? input.customThemeTitle : null,
    defaultThemeNote: input.themeKey === "custom" ? input.customThemeNote || null : null,
  };
  const weekTheme = input.themeKey === undefined ? {} : {
    themeKey: input.themeKey,
    themeTitle: input.themeKey === "custom" ? input.customThemeTitle : null,
    themeNote: input.themeKey === "custom" ? input.customThemeNote || null : null,
  };
  await getPrismaClient().socialGroup.update({ where: { id: socialGroup.id }, data: { defaultFocusMode: input.mode, defaultFocusConfigured: true, defaultTarget: input.sharedTarget ?? null, ...defaultTheme } });
  if (input.apply !== "next_week") {
    const week = await ensureCurrentWeek(getPrismaClient(), socialGroup.id, new Date());
    await getPrismaClient().groupWeek.update({ where: { id: week.id }, data: { focusMode: input.mode, focusConfigured: true, sharedTarget: input.sharedTarget ?? null, ...weekTheme } });
    await refreshWeekState(getPrismaClient(), week.id);
  }
  return c.json(await groupPayload(socialGroup.id, user.id, true));
});

router.put("/:id/commitment", zValidator("json", commitmentSchema), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const member = await assertGroupMember(c.req.param("id"), user.id);
  const group = await getPrismaClient().socialGroup.findUnique({ where: { id: c.req.param("id") }, select: { trustPolicy: true, workoutContributionsEnabled: true } });
  if (!group || group.trustPolicy !== "trusted_private" || !group.workoutContributionsEnabled) return c.json({ error: "Personal commitments are not available for this Group." }, 422);
  const input = c.req.valid("json");
  const week = await ensureCurrentWeek(getPrismaClient(), c.req.param("id"), new Date());
  if (!week.focusConfigured || !["theme", "personal_targets"].includes(week.focusMode)) return c.json({ error: "Personal commitments are not available for this weekly theme." }, 422);
  if (input.clear) {
    await getPrismaClient().groupCommitment.deleteMany({ where: { weekId: week.id, memberId: member!.id } });
  } else {
    await getPrismaClient().groupCommitment.upsert({ where: { weekId_memberId: { weekId: week.id, memberId: member!.id } }, create: { weekId: week.id, memberId: member!.id, targetCount: input.skipped ? null : input.targetCount ?? 3, skipped: input.skipped }, update: { targetCount: input.skipped ? null : input.targetCount ?? 3, skipped: input.skipped } });
  }
  await refreshWeekState(getPrismaClient(), week.id);
  return c.json(await groupPayload(c.req.param("id"), user.id, true));
});

router.post("/:id/cheers", zValidator("json", z.object({ recipientUserId: z.string().min(1), presetType })), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const member = await assertGroupMember(c.req.param("id"), user.id);
  const group = await getPrismaClient().socialGroup.findUnique({ where: { id: c.req.param("id") }, select: { trustPolicy: true, presetCheersEnabled: true } });
  if (!group || group.trustPolicy !== "trusted_private" || !group.presetCheersEnabled) return c.json({ error: "Cheers are not enabled for this Group." }, 422);
  const input = c.req.valid("json");
  const recipient = await assertGroupMember(c.req.param("id"), input.recipientUserId);
  if (!recipient || !member) return c.json({ error: "Group member not found." }, 404);
  const week = await ensureCurrentWeek(getPrismaClient(), c.req.param("id"), new Date());
  const cheer = await getPrismaClient().groupCheer.upsert({ where: { weekId_senderId_recipientId_presetType: { weekId: week.id, senderId: user.id, recipientId: input.recipientUserId, presetType: input.presetType } }, create: { groupId: c.req.param("id"), weekId: week.id, senderId: user.id, recipientId: input.recipientUserId, presetType: input.presetType }, update: {} });
  if (input.recipientUserId !== user.id) await notify(input.recipientUserId, user.id, "groupCheer", c.req.param("id"), `${user.displayName} sent you a Cheer.`, c.req.param("id"), true, cheer.id);
  return c.json({ id: cheer.id, status: "sent", group: await groupPayload(c.req.param("id"), user.id, true) }, 201);
});

router.delete("/:id/cheers/:cheerId", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  await getPrismaClient().groupCheer.deleteMany({ where: { id: c.req.param("cheerId"), groupId: c.req.param("id"), senderId: user.id } });
  return c.json({ status: "removed", group: await groupPayload(c.req.param("id"), user.id, true) });
});

router.put("/:id/calendar", zValidator("json", calendarSchema), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  const socialGroup = await getPrismaClient().socialGroup.findFirst({ where: { id: c.req.param("id"), lifecycle: { not: "archived" } } });
  if (!socialGroup || !["owner", "admin"].includes((await getPrismaClient().groupMember.findUnique({ where: { groupId_userId: { groupId: socialGroup.id, userId: user.id } }, select: { role: true } }))?.role ?? "")) return c.json({ error: "Group management access is required." }, 403);
  const value = c.req.valid("json");
  if (!validTimeZone(value.timeZone)) return c.json({ error: "A valid IANA time zone is required." }, 422);
  const currentWeek = value.apply === "now" ? await ensureCurrentWeek(getPrismaClient(), socialGroup.id, new Date()) : null;
  await getPrismaClient().socialGroup.update({ where: { id: socialGroup.id }, data: { resetWeekday: value.resetWeekday, timeZone: value.timeZone } });
  if (value.apply === "now") {
    const interval = groupWeekInterval(new Date(), value.resetWeekday, value.timeZone);
    await getPrismaClient().groupWeek.update({
      where: { id: currentWeek!.id },
      data: { startsAt: interval.startsAt, endsAt: interval.endsAt, resetWeekday: value.resetWeekday, timeZone: value.timeZone },
    });
    const activities = await getPrismaClient().activity.findMany({ where: { userId: { in: (await getPrismaClient().groupMember.findMany({ where: { groupId: socialGroup.id, status: "active" }, select: { userId: true } })).map((member) => member.userId) }, deletedAt: null, startedAt: { gte: new Date(Date.now() - 8 * 86400000) } }, select: { id: true, userId: true } });
    for (const activity of activities) await reconcileActivityToGroups(activity.userId, activity.id);
  }
  return c.json(await groupPayload(socialGroup.id, user.id, true));
});

router.put("/:id/notifications", zValidator("json", z.object({ muted: z.boolean() })), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  await getPrismaClient().groupMember.update({ where: { groupId_userId: { groupId: c.req.param("id"), userId: user.id } }, data: { notificationMuted: c.req.valid("json").muted } });
  return c.json(await groupPayload(c.req.param("id"), user.id, true));
});

router.post("/:id/transfer", zValidator("json", transferSchema), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  try {
    await assertGroupMember(c.req.param("id"), user.id);
    const socialGroup = await getPrismaClient().socialGroup.findFirst({ where: { id: c.req.param("id"), ownerId: user.id, lifecycle: { not: "archived" } } });
    if (!socialGroup) return c.json({ error: "Owner access is required." }, 403);
    await transferGroupOwnership(socialGroup.id, user.id, c.req.valid("json").recipientUserId);
    await notify(c.req.valid("json").recipientUserId, user.id, "groupOwnershipTransferred", socialGroup.id, `${user.displayName} transferred Group ownership.`, socialGroup.id, false);
    return c.json(await groupPayload(socialGroup.id, user.id, true));
  } catch (error) { return groupError(c, error); }
});

router.post("/:id/leave", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const member = await assertGroupMember(c.req.param("id"), user.id);
  if (member?.role === "owner") return c.json({ error: "Transfer ownership before leaving." }, 422);
  const groupId = c.req.param("id");
  const now = new Date();
  await getPrismaClient().$transaction(async (tx) => {
    const changed = await tx.groupMember.updateMany({ where: { groupId, userId: user.id, status: "active", role: { not: "owner" } }, data: { status: "left" } });
    if (!changed.count) throw new Error("Group membership changed during leave");
    await tx.activityEventParticipant.updateMany({ where: { userId: user.id, startedAt: { not: null }, activityEvent: { groupId } }, data: { voiceEndedAt: now } });
    await tx.activityEventParticipant.updateMany({ where: { userId: user.id, status: "going", activityEvent: { groupId, startsAt: { gt: now } } }, data: { status: "left", arrivedAt: null, finishedAt: null } });
    await tx.liveGroupParticipant.updateMany({ where: { userId: user.id, status: { in: ["active", "stale"] }, session: { activityEvent: { groupId } } }, data: { status: "left", locationConsentConfirmed: false, leftAt: now, lastLocationAt: null, lastLocation: Prisma.DbNull, lastActivitySnapshot: Prisma.DbNull } });
  });
  await normalizeGroupAfterMembershipChange(c.req.param("id"), user.id);
  return c.json({ ok: true });
});

router.delete("/:id/members/:memberUserId", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  const socialGroup = await getPrismaClient().socialGroup.findFirst({ where: { id: c.req.param("id"), lifecycle: { not: "archived" } } });
  const actingRole = socialGroup ? (await getPrismaClient().groupMember.findUnique({ where: { groupId_userId: { groupId: socialGroup.id, userId: user.id } }, select: { role: true } }))?.role : null;
  if (!socialGroup || !["owner", "admin"].includes(actingRole ?? "")) return c.json({ error: "Group management access is required." }, 403);
  if (c.req.param("memberUserId") === user.id) return c.json({ error: "Transfer ownership before removing yourself." }, 422);
  const target = await getPrismaClient().groupMember.findUnique({ where: { groupId_userId: { groupId: socialGroup.id, userId: c.req.param("memberUserId") } }, select: { role: true, status: true } });
  if (!target || target.status !== "active") return c.json({ error: "Member not found." }, 404);
  if (target.role === "owner" || (actingRole === "admin" && target.role === "admin")) return c.json({ error: "That member cannot be removed by this role." }, 403);
  await getPrismaClient().$transaction(async tx => {
    await tx.groupMember.update({ where: { groupId_userId: { groupId: socialGroup.id, userId: c.req.param("memberUserId") } }, data: { status: "removed", removedAt: new Date() } });
    await tx.activityEventParticipant.updateMany({ where: { userId: c.req.param("memberUserId"), startedAt: { not: null }, activityEvent: { groupId: socialGroup.id } }, data: { voiceEndedAt: new Date() } });
    await tx.liveGroupParticipant.updateMany({ where: { userId: c.req.param("memberUserId"), status: { in: ["active", "stale"] }, session: { activityEvent: { groupId: socialGroup.id } } }, data: { status: "left", locationConsentConfirmed: false, leftAt: new Date(), lastLocationAt: null, lastLocation: Prisma.DbNull, lastActivitySnapshot: Prisma.DbNull } });
  });
  await normalizeGroupAfterMembershipChange(socialGroup.id, c.req.param("memberUserId"));
  return c.json(await groupPayload(socialGroup.id, user.id, true));
});

router.patch("/:id/members/:memberUserId/role", zValidator("json", roleSchema), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const member = await assertGroupMember(c.req.param("id"), user.id);
  if (!member || member.role !== "owner") return c.json({ error: "Only the owner can change roles." }, 403);
  if (c.req.param("memberUserId") === user.id) return c.json({ error: "The owner role cannot be changed here." }, 422);
  const target = await getPrismaClient().groupMember.findUnique({ where: { groupId_userId: { groupId: c.req.param("id"), userId: c.req.param("memberUserId") } } });
  if (!target || target.status !== "active") return c.json({ error: "Member not found." }, 404);
  await getPrismaClient().groupMember.update({ where: { id: target.id }, data: { role: c.req.valid("json").role } });
  return c.json(await groupPayload(c.req.param("id"), user.id, true));
});

router.get("/:id/notices", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  const notices = await getPrismaClient().groupNotice.findMany({ where: { groupId: c.req.param("id"), deletedAt: null }, select: { id: true, title: true, body: true, activityEventId: true, pinned: true, publishedAt: true, editedAt: true }, orderBy: [{ pinned: "desc" }, { publishedAt: "desc" }], take: 50 });
  return c.json({ notices });
});

router.post("/:id/notices", zValidator("json", noticeSchema), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const member = await assertGroupMember(c.req.param("id"), user.id);
  if (!member || !["owner", "admin"].includes(member.role)) return c.json({ error: "Group management access is required." }, 403);
  const group = await getPrismaClient().socialGroup.findUnique({ where: { id: c.req.param("id") }, select: { noticesEnabled: true, lifecycle: true } });
  if (!group?.noticesEnabled) return c.json({ error: "Notices are not enabled for this Group." }, 422);
  if (group.lifecycle === "archived") return c.json({ error: "Archived Groups cannot publish notices." }, 409);
  const noticeInput = c.req.valid("json");
  if (noticeInput.activityEventId) {
    const event = await getPrismaClient().activityEvent.findFirst({ where: { id: noticeInput.activityEventId, groupId: c.req.param("id") }, select: { id: true } });
    if (!event) return c.json({ error: "The referenced activity does not belong to this Group." }, 422);
  }
  const notice = await getPrismaClient().groupNotice.create({ data: { groupId: c.req.param("id"), authorId: user.id, ...noticeInput } });
  return c.json({ notice, group: await groupPayload(c.req.param("id"), user.id, true) }, 201);
});

router.patch("/:id/notices/:noticeId", zValidator("json", noticeSchema.partial()), async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const member = await assertGroupMember(c.req.param("id"), user.id);
  if (!member || !["owner", "admin"].includes(member.role)) return c.json({ error: "Group management access is required." }, 403);
  const notice = await getPrismaClient().groupNotice.updateMany({ where: { id: c.req.param("noticeId"), groupId: c.req.param("id"), deletedAt: null }, data: { ...c.req.valid("json"), editedAt: new Date() } });
  if (!notice.count) return c.json({ error: "Notice not found." }, 404);
  return c.json({ group: await groupPayload(c.req.param("id"), user.id, true) });
});

router.delete("/:id/notices/:noticeId", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const member = await assertGroupMember(c.req.param("id"), user.id);
  if (!member || !["owner", "admin"].includes(member.role)) return c.json({ error: "Group management access is required." }, 403);
  await getPrismaClient().groupNotice.updateMany({ where: { id: c.req.param("noticeId"), groupId: c.req.param("id"), deletedAt: null }, data: { deletedAt: new Date() } });
  return c.json({ group: await groupPayload(c.req.param("id"), user.id, true) });
});

router.post("/:id/notices/read", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  const latest = await getPrismaClient().groupNotice.findFirst({ where: { groupId: c.req.param("id"), deletedAt: null }, orderBy: { publishedAt: "desc" }, select: { id: true } });
  await getPrismaClient().groupNoticeRead.upsert({ where: { groupId_userId: { groupId: c.req.param("id"), userId: user.id } }, create: { groupId: c.req.param("id"), userId: user.id, lastSeenNoticeId: latest?.id }, update: { lastSeenNoticeId: latest?.id } });
  return c.json({ group: await groupPayload(c.req.param("id"), user.id, true) });
});

router.post("/:id/invite-links", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const member = await assertGroupMember(c.req.param("id"), user.id);
  if (!member || !["owner", "admin"].includes(member.role)) return c.json({ error: "Group management access is required." }, 403);
  const group = await getPrismaClient().socialGroup.findUnique({ where: { id: c.req.param("id") }, select: { id: true, lifecycle: true, joinPolicy: true, visibility: true } });
  if (!group || group.lifecycle === "archived") return c.json({ error: "Archived Groups cannot create invite links." }, 409);
  const rawToken = randomBytes(32).toString("base64url");
  const link = await getPrismaClient().groupInviteLink.create({ data: { groupId: group.id, creatorId: user.id, tokenDigest: createHash("sha256").update(rawToken).digest("hex"), expiresAt: new Date(Date.now() + 30 * 86400000) } });
  return c.json({ id: link.id, token: rawToken, expiresAt: link.expiresAt, url: `https://plainstride.ai/invite/group/${rawToken}` }, 201);
});

router.delete("/:id/invite-links/:linkId", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  const member = await assertGroupMember(c.req.param("id"), user.id);
  if (!member || !["owner", "admin"].includes(member.role)) return c.json({ error: "Group management access is required." }, 403);
  await getPrismaClient().groupInviteLink.updateMany({ where: { id: c.req.param("linkId"), groupId: c.req.param("id"), revokedAt: null }, data: { revokedAt: new Date() } });
  return c.json({ group: await groupPayload(c.req.param("id"), user.id, true) });
});

router.post("/:id/archive", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  const result = await getPrismaClient().$transaction(async tx => {
    const changed = await tx.socialGroup.updateMany({ where: { id: c.req.param("id"), ownerId: user.id, lifecycle: { not: "archived" } }, data: { lifecycle: "archived" } });
    if (changed.count) await tx.activityEventParticipant.updateMany({ where: { startedAt: { not: null }, activityEvent: { groupId: c.req.param("id") } }, data: { voiceEndedAt: new Date() } });
    return changed;
  });
  if (!result.count) return c.json({ error: "Group not found." }, 404);
  return c.json(await groupPayload(c.req.param("id"), user.id, true));
});

router.post("/:id/weeks/:weekId/presentation", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  try {
    await assertGroupMember(c.req.param("id"), user.id);
    const result = await getPrismaClient().groupWeekPresentation.updateMany({ where: { weekId: c.req.param("weekId"), userId: user.id, presentedAt: null, week: { groupId: c.req.param("id"), state: "completed" } }, data: { presentedAt: new Date() } });
    return c.json({ presented: result.count > 0 });
  } catch (error) { return groupError(c, error); }
});

router.post("/:id/reactivate", async (c) => {
  const user = await requireGroupUser(c);
  if (user instanceof Response) return user;
  await assertGroupMember(c.req.param("id"), user.id);
  const activeCount = await getPrismaClient().groupMember.count({ where: { groupId: c.req.param("id"), status: "active" } });
  const result = await getPrismaClient().socialGroup.updateMany({ where: { id: c.req.param("id"), ownerId: user.id, lifecycle: "archived" }, data: { lifecycle: activeCount >= 2 ? "active" : "awaiting_members" } });
  if (!result.count) return c.json({ error: "Group not found." }, 404);
  return c.json(await groupPayload(c.req.param("id"), user.id, true));
});

async function requireGroupUser(c: Context<AppEnv>) {
  const unavailable = requireDatabase(c);
  if (unavailable) return unavailable;
  const user = await getAuthenticatedAppUser(c);
  return user ?? c.json({ error: "Authentication is required." }, 401);
}

function groupError(c: Context<AppEnv>, error: unknown) {
  if (error instanceof GroupDomainError) {
    const status = error.code === "not_a_member" ? 403 : 409;
    console.warn("[socialGroup] request rejected", { operation: `${c.req.method} ${c.req.routePath}`, status, code: error.code });
    return c.json({ error: error.message, code: error.code }, status);
  }
  console.error("[socialGroup] request failed", { operation: `${c.req.method} ${c.req.routePath}`, status: 500, errorType: error instanceof Error ? error.name : "unknown" });
  return c.json({ error: "Group operation failed." }, 500);
}

router.onError((error, c) => groupError(c, error));

async function notify(recipientId: string, actorId: string, type: string, objectId: string, message: string, groupId?: string, respectMute = true, dedupeReference = objectId) {
  if (respectMute && groupId) {
    const member = await getPrismaClient().groupMember.findUnique({ where: { groupId_userId: { groupId, userId: recipientId } }, select: { notificationMuted: true, status: true } });
    if (member?.status === "active" && member.notificationMuted) return;
  }
  const dedupeKey = `${type}:${dedupeReference}:${recipientId}`;
  await getPrismaClient().socialNotification.upsert({ where: { dedupeKey }, create: { recipientId, actorId, type, objectId, message, dedupeKey }, update: { message } });
}

async function normalizeGroupAfterMembershipChange(groupId: string, departingUserId: string) {
  const prisma = getPrismaClient();
  const activeCount = await prisma.groupMember.count({ where: { groupId, status: "active" } });
  await prisma.socialGroup.updateMany({ where: { id: groupId, lifecycle: { not: "archived" } }, data: { lifecycle: activeCount >= 2 ? "active" : "awaiting_members" } });
}

function normalizeSearchName(value: string) {
  return value.trim().normalize("NFKC").toLocaleLowerCase().replace(/\s+/g, " ");
}

export default router;
