import { Prisma, type PrismaClient } from "@prisma/client";
import { z } from "zod";
import { replaceMeasurementPhoto } from "./measurementPhotos.js";

export const measurementUUID = z.string().uuid().transform(id => id.toLowerCase());
export const measurementDate = z.string().date().refine(date => !date.startsWith("0000"))
  .transform(date => new Date(`${date}T00:00:00.000Z`));
export const weightGrams = z.number().int().min(1).max(1_000_000);

export class WeighInMutationError extends Error {
  constructor(readonly code: "weigh_in_not_found" | "weigh_in_create_conflict" | "day_conflict" | "weigh_in_stale_revision" | "measurement_photo_not_found") {
    super(code);
  }
}

const entrySelection = {
  id: true, measuredOn: true, weightGrams: true, revision: true, photo: { select: { id: true } },
} satisfies Prisma.WeighInSelect;

type Entry = Prisma.WeighInGetPayload<{ select: typeof entrySelection }>;

function entryDTO(entry: Entry) {
  return { id: entry.id, measuredOn: entry.measuredOn!.toISOString().slice(0, 10), weightGrams: entry.weightGrams!,
    revision: entry.revision, hasPhoto: entry.photo !== null };
}

export async function listWeighIns(db: PrismaClient, userId: string, range: { from?: Date; to?: Date; before?: Date; limit: number }) {
  const end = range.to && range.before ? new Date(Math.min(range.to.getTime(), range.before.getTime())) : range.to ?? range.before;
  const rows = await db.weighIn.findMany({
    where: { userId, measuredOn: { not: null, gte: range.from, lt: end } },
    select: entrySelection, orderBy: { measuredOn: "desc" }, take: range.limit + 1,
  });
  const entries = rows.slice(0, range.limit).map(entryDTO);
  return { entries, nextBefore: rows.length > range.limit ? entries.at(-1)!.measuredOn : null };
}

export async function findWeighIn(db: PrismaClient, userId: string, id: string) {
  const entry = await db.weighIn.findUnique({ where: { userId_id: { userId, id } }, select: entrySelection });
  if (!entry?.measuredOn) throw new WeighInMutationError("weigh_in_not_found");
  return entryDTO(entry);
}

// Account date collisions and optimistic edits share one lock across server instances.
async function mutate<T>(db: PrismaClient, userId: string, operation: (tx: Prisma.TransactionClient) => Promise<T>) {
  try {
    return await db.$transaction(async tx => {
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtextextended(${'weigh-in:' + userId}, 0))`;
      // Hold the account before locking child rows so deletion can cascade safely.
      await tx.$queryRaw`SELECT 1 FROM "User" WHERE "id" = ${userId} FOR KEY SHARE`;
      return operation(tx);
    });
  } catch (error) {
    if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002"
      && Array.isArray(error.meta?.target) && error.meta.target.includes("measuredOn")) {
      throw new WeighInMutationError("day_conflict");
    }
    throw error;
  }
}

export function createWeighIn(db: PrismaClient, userId: string, input: {
  id: string; measuredOn: Date; weightGrams: number; photoUploadId?: string;
}) {
  return mutate(db, userId, async tx => {
    const { id, measuredOn, weightGrams, photoUploadId } = input;
    const where = { userId_id: { userId, id } };
    const saved = await tx.weighIn.findUnique({ where, select: entrySelection });
    if (saved) {
      if (!saved.measuredOn) throw new WeighInMutationError("weigh_in_not_found");
      if (saved.measuredOn.getTime() !== measuredOn.getTime() || saved.weightGrams !== weightGrams
        || saved.photo?.id !== photoUploadId) throw new WeighInMutationError("weigh_in_create_conflict");
      return { created: false, entry: entryDTO(saved) };
    }
    await tx.weighIn.create({ data: { userId, id, measuredOn, weightGrams }, select: { id: true } });
    if (photoUploadId && !await replaceMeasurementPhoto(tx, userId, { weighInId: id }, photoUploadId)) {
      throw new WeighInMutationError("measurement_photo_not_found");
    }
    return { created: true, entry: entryDTO(await tx.weighIn.findUniqueOrThrow({ where, select: entrySelection })) };
  });
}

export function updateWeighIn(db: PrismaClient, userId: string, id: string, revision: number, change: {
  measuredOn?: Date; weightGrams?: number; photoUploadId?: string | null;
} | null) {
  return mutate(db, userId, async tx => {
    const where = { userId_id: { userId, id } };
    const saved = await tx.weighIn.findUnique({ where, select: entrySelection });
    if (!saved?.measuredOn) throw new WeighInMutationError("weigh_in_not_found");
    if (saved.revision !== revision) throw new WeighInMutationError("weigh_in_stale_revision");
    const photoUploadId = change === null ? null : change.photoUploadId;
    if (photoUploadId !== undefined && !await replaceMeasurementPhoto(tx, userId, { weighInId: id }, photoUploadId)) {
      throw new WeighInMutationError("measurement_photo_not_found");
    }
    const entry = await tx.weighIn.update({ where, data: {
      measuredOn: change === null ? null : change.measuredOn,
      weightGrams: change === null ? null : change.weightGrams,
      revision: { increment: 1 },
    }, select: entrySelection });
    return change === null ? null : entryDTO(entry);
  });
}
