import { createHash, randomBytes } from "node:crypto";
import { Prisma } from "@prisma/client";
import { getPrismaClient } from "./prisma.js";
import { GroupDomainError } from "./groups.js";
import { membershipTransaction } from "./groupMembership.js";
import { lockedGroup } from "./groupLock.js";

export const communitySharePurpose = "community_share";
// Domain separation keeps public share capabilities out of legacy direct-admission lookups,
// including older serving revisions that do not enforce the purpose column.
export const tokenDigest = (token: string) => createHash("sha256").update("plainstride:community_share:v1:").update(token).digest("hex");
type ShareCandidate = {
  purpose: string; revokedAt?: Date | null; expiresAt?: Date | null; maxUses?: number | null; useCount?: number;
  group: { lifecycle: string; trustPolicy: string; visibility: string; joinPolicy: string };
};
// Match the existing community Group projection without weakening private Group policy.
function shareJoinPolicy(group: { trustPolicy: string; joinPolicy: string }) {
  return group.trustPolicy === "community" && group.joinPolicy === "invite_only" ? "request" : group.joinPolicy;
}
export function shareLinkAvailable(link: ShareCandidate | null, now = new Date()) {
  return Boolean(link && link.purpose === communitySharePurpose && !link.revokedAt
    && (!link.expiresAt || link.expiresAt > now) && (link.maxUses == null || (link.useCount ?? 0) < link.maxUses)
    && link.group.lifecycle === "active" && link.group.trustPolicy === "community"
    && ["public", "unlisted"].includes(link.group.visibility) && ["open", "request"].includes(shareJoinPolicy(link.group)));
}
export async function loadCommunityShare(token: string, db: Prisma.TransactionClient = getPrismaClient()) {
  const link = await db.groupInviteLink.findUnique({ where: { tokenDigest: tokenDigest(token) }, include: { group: true } });
  if (!shareLinkAvailable(link)) throw new GroupDomainError("invitation_unavailable", "This Group invitation is unavailable.");
  return link!;
}
export async function createCommunityShare(groupId: string, userId: string) {
  const token = randomBytes(32).toString("base64url");
  await membershipTransaction(async tx => {
    await lockedGroup(tx, groupId);
    const member = await tx.groupMember.findUnique({ where: { groupId_userId: { groupId, userId } }, include: { group: true } });
    if (!member || member.status !== "active" || !["owner", "admin"].includes(member.role)) throw new GroupDomainError("not_a_member", "Group management access is required.");
    if (!shareLinkAvailable({ purpose: communitySharePurpose, group: member.group })) throw new GroupDomainError("invitation_unavailable", "This Group cannot be shared.");
    await tx.groupInviteLink.create({ data: { groupId, creatorId: userId, purpose: communitySharePurpose, tokenDigest: tokenDigest(token), expiresAt: new Date(Date.now() + 30 * 86400000) } });
  });
  return token;
}
// Explicit projection: never spread an event/group record into this public capability response.
export function communityPreview(group: { id: string; name: string; description: string | null; city: string | null; trustPolicy: string; joinPolicy: string }, event?: { title: string; activityType: string | null; startsAt: Date; endsAt: Date } | null) {
  return { groupId: group.id, name: group.name, description: group.description, city: group.city,
    joinPolicy: shareJoinPolicy(group) as "open" | "request",
    nextEvent: event ? { title: event.title, activityType: event.activityType ?? "running", startsAt: event.startsAt,
      durationMinutes: Math.max(1, Math.round((event.endsAt.getTime() - event.startsAt.getTime()) / 60000)) } : null };
}
export async function communitySharePreview(token: string) {
  const link = await loadCommunityShare(token);
  const event = await getPrismaClient().activityEvent.findFirst({ where: { groupId: link.groupId, status: "scheduled", startsAt: { gte: new Date() } }, select: { title: true, activityType: true, startsAt: true, endsAt: true }, orderBy: { startsAt: "asc" } });
  return { ...communityPreview(link.group, event), imageUrl: link.group.imageStorageKey ? `https://plainstride.ai/invite/community/${encodeURIComponent(token)}/image` : null };
}
