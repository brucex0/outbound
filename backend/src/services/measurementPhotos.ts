import { createHash } from "node:crypto";
import type { Prisma, PrismaClient } from "@prisma/client";

export const measurementPhotoPurposes = ["scale_reading", "equipment_display"] as const;
type MeasurementPhotoPurpose = typeof measurementPhotoPurposes[number];
const stagingDurationMs = 24 * 60 * 60 * 1000;
const purgeBatchSize = 100;

type PhotoBinding = { weighInId: string } | { activityId: string };

export async function stageMeasurementPhoto(db: PrismaClient, userId: string, id: string, purpose: MeasurementPhotoPurpose, jpeg: Buffer) {
  const digest = createHash("sha256").update(jpeg).digest("hex");
  const now = new Date();
  const expiresAt = new Date(now.getTime() + stagingDurationMs);
  // The UUID identifies one upload. Retries cannot modify attached bytes or refresh live staging.
  const rows = await db.$queryRaw<{ id: string }[]>`
    INSERT INTO "MeasurementPhoto" ("userId", "id", "purpose", "jpeg", "digest", "expiresAt")
    VALUES (${userId}, ${id}::uuid, ${purpose}, ${jpeg}, ${digest}, ${expiresAt})
    ON CONFLICT ("userId", "id") DO UPDATE SET "expiresAt" = CASE
        WHEN "MeasurementPhoto"."expiresAt" <= ${now} THEN EXCLUDED."expiresAt"
        ELSE "MeasurementPhoto"."expiresAt"
      END
    WHERE "MeasurementPhoto"."purpose" = EXCLUDED."purpose" AND "MeasurementPhoto"."digest" = EXCLUDED."digest"
    RETURNING "id"
  `;
  return rows[0]?.id ?? null;
}

/** The caller owns the target's mutation lock and must roll back if the upload is unavailable. */
export async function replaceMeasurementPhoto(tx: Prisma.TransactionClient, userId: string, binding: PhotoBinding, photoId: string | null) {
  const where = { userId, ...binding };
  const current = await tx.measurementPhoto.findFirst({ where, select: { id: true } });
  if ((current?.id ?? null) === photoId) return true;
  if (current) await tx.measurementPhoto.delete({ where: { userId_id: { userId, id: current.id } } });
  if (!photoId) return true;

  const bound = await tx.measurementPhoto.updateMany({
    where: { userId, id: photoId, purpose: "weighInId" in binding ? "scale_reading" : "equipment_display",
      expiresAt: { gt: new Date() }, weighInId: null, activityId: null },
    data: { ...binding, expiresAt: null },
  });
  return bound.count === 1;
}

/** Bounded eviction also runs independently from mutation transactions. Live bindings win row-lock races. */
export function purgeExpiredMeasurementPhotos(db: PrismaClient, cutoff = new Date()) {
  return db.$executeRaw`
    DELETE FROM "MeasurementPhoto" AS photo
    USING (SELECT "userId", "id" FROM "MeasurementPhoto" WHERE "expiresAt" <= ${cutoff}
      ORDER BY "expiresAt", "userId", "id" LIMIT ${purgeBatchSize} FOR UPDATE SKIP LOCKED) AS expired
    WHERE photo."userId" = expired."userId" AND photo."id" = expired."id"
  `;
}
