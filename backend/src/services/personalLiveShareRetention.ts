import type { Prisma, PrismaClient } from "@prisma/client";

export const PERSONAL_LIVE_SHARE_RETENTION_MS = 24 * 60 * 60 * 1000;

type ShareEnd = { endedAt: Date | null; expiresAt: Date };

/** Expiry is terminal even if the client reports an end later or never reports one. */
export function personalLiveShareEffectiveEnd(share: ShareEnd): Date {
  return new Date(Math.min(share.endedAt?.getTime() ?? Infinity, share.expiresAt.getTime()));
}

export function personalLiveShareSnapshotAvailable(share: ShareEnd, now = new Date()): boolean {
  return now.getTime() < personalLiveShareEffectiveEnd(share).getTime() + PERSONAL_LIVE_SHARE_RETENTION_MS;
}

export function personalLiveSharePurgeWhere(now = new Date()): Prisma.SafetyLiveShareWhereInput {
  const cutoff = new Date(now.getTime() - PERSONAL_LIVE_SHARE_RETENTION_MS);
  return { OR: [{ endedAt: { lte: cutoff } }, { expiresAt: { lte: cutoff } }] };
}

/** A single atomic predicate; foreign-key cascades remove only personal share children. */
export async function purgePersonalLiveShares(db: Pick<PrismaClient, "safetyLiveShare">, now = new Date()) {
  return db.safetyLiveShare.deleteMany({ where: personalLiveSharePurgeWhere(now) });
}
