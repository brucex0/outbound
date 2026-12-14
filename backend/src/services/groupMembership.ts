import { Prisma } from "@prisma/client";
import { lockedGroup, isRetryableGroupTransaction } from "./groupLock.js";
import { getPrismaClient } from "./prisma.js";
import { compactPerson } from "./apiAssetURLs.js";
import { GroupDomainError } from "./groups.js";

type Database = Prisma.TransactionClient;
const personSelect = { id: true, displayName: true, avatarUrl: true } as const;

export async function membershipTransaction<T>(operation: (db: Database) => Promise<T>): Promise<T> {
  for (let attempt = 0; attempt < 3; attempt++) {
    try {
      return await getPrismaClient().$transaction(operation, { isolationLevel: Prisma.TransactionIsolationLevel.Serializable });
    } catch (error) {
      if (!isRetryableGroupTransaction(error)) throw error;
      // Concurrent admissions/reviews are normal; retry the whole decision with
      // fresh policy, membership and capacity rather than a stale partial write.
      console.info("[socialGroup] retrying membership transaction", { operation: "change group membership", attempt: attempt + 1 });
    }
  }
  throw new GroupDomainError("concurrent_update", "The Group changed. Try again.");
}

// Rechecked at delivery, acceptance and approval: an old invitation is never an
// authority to bypass current membership, connection, block or archive rules.
export async function assertInvitationEligibility(groupId: string, senderId: string, recipientId: string, db: Database = getPrismaClient(), requireMemberConnection = false) {
  const group = await db.socialGroup.findUnique({ where: { id: groupId } });
  const sender = await db.groupMember.findUnique({ where: { groupId_userId: { groupId, userId: senderId } } });
  if (!group || group.lifecycle === "archived" || sender?.status !== "active" || (group.trustPolicy === "trusted_private" && !group.ownerId)) throw new GroupDomainError("invitation_unavailable", "This Group invitation is unavailable.");
  const members = await db.groupMember.findMany({ where: { groupId, status: "active" }, select: { userId: true } });
  const blocked = await db.socialBlock.findFirst({ where: { OR: [...new Set([...members.map((m) => m.userId), senderId])].flatMap((id) => [{ blockerId: recipientId, blockedId: id }, { blockerId: id, blockedId: recipientId }]) }, select: { id: true } });
  if (blocked) throw new GroupDomainError("blocked", "This Group invitation is unavailable.");
  const requiredConnections = group.trustPolicy === "trusted_private" ? [senderId, group.ownerId] : requireMemberConnection ? [senderId] : [];
  // Member invite pickers use accepted connections at delivery. Community
  // invitations retain their block-only acceptance rule. Private Groups also
  // retain the owner's connection boundary at every step.
  for (const id of new Set(requiredConnections.filter((id): id is string => Boolean(id)))) {
    if (id === recipientId) continue;
    const connection = await db.connection.findFirst({ where: { status: "accepted", OR: [{ requesterId: id, addresseeId: recipientId }, { requesterId: recipientId, addresseeId: id }] }, select: { id: true } });
    if (!connection) throw new GroupDomainError("accepted_connection_required", "An accepted connection is required for this invitation.");
  }
  return { group, sender };
}

export async function membershipControls(groupId: string, viewerId: string) {
  const db = getPrismaClient();
  const member = await db.groupMember.findUnique({ where: { groupId_userId: { groupId, userId: viewerId } }, select: { role: true, status: true } });
  const canReview = member?.status === "active" && ["owner", "admin"].includes(member.role);
  const [joinRequests, pendingRequestCount] = canReview ? await Promise.all([
    db.groupJoinRequest.findMany({ where: { groupId, status: "pending" }, include: { requester: { select: personSelect }, sourceInvitation: { select: { sender: { select: personSelect } } } }, orderBy: [{ createdAt: "asc" }, { id: "asc" }], take: 50 }),
    db.groupJoinRequest.count({ where: { groupId, status: "pending" } }),
  ]) : [[], 0] as const;
  return { pendingRequestCount, joinRequests: joinRequests.map((request) => ({ id: request.id, requester: compactPerson(request.requester), inviter: request.sourceInvitation ? compactPerson(request.sourceInvitation.sender) : null, createdAt: request.createdAt })) };
}

export async function notifyMembershipReview(groupId: string, requesterId: string, requestId: string) {
  const db = getPrismaClient();
  const managers = await db.groupMember.findMany({ where: { groupId, status: "active", role: { in: ["owner", "admin"] } }, select: { userId: true } });
  await db.socialNotification.createMany({ data: managers.map(({ userId }) => ({ recipientId: userId, actorId: requesterId, type: "groupJoinRequest", objectId: groupId, message: "A Group membership request is ready for review.", dedupeKey: `groupJoinRequest:${requestId}:${userId}` })), skipDuplicates: true });
}

// Canonical community admission: ordinary requests and shared links follow the same policy.
export async function requestCommunityMembership(groupId: string, user: { id: string; displayName: string; avatarUrl: string | null }, idempotencyKey?: string, validate?: (tx: Database) => Promise<unknown>) {
  const result = await membershipTransaction(async (tx) => {
    if (!await tx.socialGroup.findUnique({ where: { id: groupId }, select: { id: true } })) throw new GroupDomainError("group_unavailable", "This Group is unavailable.");
    await lockedGroup(tx, groupId);
    if (validate) await validate(tx);
    const group = await tx.socialGroup.findUnique({ where: { id: groupId } });
    if (!group || group.trustPolicy !== "community" || group.lifecycle === "archived") throw new GroupDomainError("group_unavailable", "This Group is unavailable.");
    const existing = await tx.groupMember.findUnique({ where: { groupId_userId: { groupId: group.id, userId: user.id } } });
    if (existing?.status === "active") return { groupId: group.id, request: null };
    const members = await tx.groupMember.findMany({ where: { groupId: group.id, status: "active" }, select: { userId: true } });
    const block = await tx.socialBlock.findFirst({ where: { OR: members.flatMap((member) => [{ blockerId: user.id, blockedId: member.userId }, { blockerId: member.userId, blockedId: user.id }]) }, select: { id: true } });
    if (block) throw new GroupDomainError("blocked", "This Group is unavailable.");
    if (members.length >= group.memberLimit) throw new GroupDomainError("capacity", "This Group is full.");
    if (group.joinPolicy === "open") {
      await tx.groupMember.upsert({ where: { groupId_userId: { groupId: group.id, userId: user.id } }, create: { groupId: group.id, userId: user.id, role: "member", displayNameSnapshot: user.displayName, avatarUrlSnapshot: user.avatarUrl }, update: { status: "active", role: "member", joinedAt: new Date(), removedAt: null, displayNameSnapshot: user.displayName, avatarUrlSnapshot: user.avatarUrl } });
      await tx.groupJoinRequest.updateMany({ where: { groupId: group.id, requesterId: user.id, status: "pending" }, data: { status: "approved", decisionAt: new Date() } });
      await tx.groupInvitation.updateMany({ where: { groupId: group.id, recipientId: user.id, status: "awaiting_approval" }, data: { status: "accepted" } });
      await tx.socialGroup.update({ where: { id: group.id }, data: { lifecycle: "active" } });
      return { groupId: group.id, request: null };
    }
    const prior = await tx.groupJoinRequest.findUnique({ where: { groupId_requesterId: { groupId: group.id, requesterId: user.id } } });
    const request = prior?.status === "pending" ? prior : await tx.groupJoinRequest.upsert({ where: { groupId_requesterId: { groupId: group.id, requesterId: user.id } }, create: { groupId: group.id, requesterId: user.id, idempotencyKey: idempotencyKey ?? crypto.randomUUID() }, update: { sourceInvitationId: null, status: "pending", reviewerId: null, decisionAt: null, createdAt: new Date() } });
    return { groupId: group.id, request };
  });
  if (result.request) await notifyMembershipReview(result.groupId, user.id, result.request.id);
  else await getPrismaClient().socialNotification.deleteMany({ where: { type: "groupJoinRequest", objectId: result.groupId, actorId: user.id } });
  return result;
}
