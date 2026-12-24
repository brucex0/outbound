import type { Prisma, PrismaClient } from "@prisma/client";
import { lockPlanningUser } from "./planning/persistence.js";

export const activityJournalSelect = {
  revision: true,
  mutationId: true,
  note: true,
  tags: true,
} satisfies Prisma.ActivityJournalSelect;

type JournalMutation = {
  baseRevision: number;
  mutationId: string;
  note: string;
  tags: string[];
};

export async function saveActivityJournal(
  prisma: PrismaClient,
  userId: string,
  activityId: string,
  readCompatibility: Prisma.ActivityWhereInput,
  mutation: JournalMutation,
) {
  return prisma.$transaction(async transaction => {
    await lockPlanningUser(transaction, userId);
    const activeActivity = { id: activityId, userId, deletedAt: null, AND: [readCompatibility] };
    const activity = await transaction.activity.findFirst({
      where: activeActivity,
      select: { updatedAt: true, journal: { select: activityJournalSelect } },
    });
    if (!activity) return null;

    const current = activity.journal;
    if (current?.mutationId === mutation.mutationId) {
      return { result: "saved" as const, journal: current, changed: false };
    }
    if ((current?.revision ?? 0) !== mutation.baseRevision) {
      return { result: "conflict" as const, journal: current, changed: false };
    }

    // Advance the owner history cursor without changing the client's activity
    // edit version or running upload, planning, and Social reconciliation.
    const updatedAt = new Date(Math.max(Date.now(), activity.updatedAt.getTime() + 1));
    const stillActive = await transaction.activity.updateMany({ where: activeActivity, data: { updatedAt } });
    if (!stillActive.count) return null;

    const { mutationId, note, tags } = mutation;
    const version = { revision: mutation.baseRevision + 1, mutationId, note, tags };
    const journal = await transaction.activityJournal.upsert({
      where: { activityId },
      create: { activityId, ...version },
      update: version,
      select: activityJournalSelect,
    });
    return { result: "saved" as const, journal, changed: true };
  });
}
