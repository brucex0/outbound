BEGIN;

-- Unapplied pilot: series scope belongs to the canonical Invitation.
ALTER TABLE "Invitation" ADD COLUMN "seriesFamilyId" TEXT;
CREATE INDEX "Invitation_seriesFamilyId_status_idx" ON "Invitation"("seriesFamilyId", "status");

-- CreateTable
CREATE TABLE "WeeklyRunGuest" (
    "id" TEXT NOT NULL,
    "activityEventId" TEXT NOT NULL,
    "email" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "confirmedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "withdrawnAt" TIMESTAMP(3),

    CONSTRAINT "WeeklyRunGuest_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "WeeklyRunGuestAttempt" (
    "id" TEXT NOT NULL,
    "linkId" TEXT NOT NULL,
    "activityEventId" TEXT NOT NULL,
    "startsAt" TIMESTAMP(3) NOT NULL,
    "email" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "tokenHash" TEXT NOT NULL,
    "expiresAt" TIMESTAMP(3) NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "consumedAt" TIMESTAMP(3),
    "guestId" TEXT,

    CONSTRAINT "WeeklyRunGuestAttempt_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "WeeklyRunGuest_activityEventId_email_key" ON "WeeklyRunGuest"("activityEventId", "email");

-- CreateIndex
CREATE UNIQUE INDEX "WeeklyRunGuestAttempt_tokenHash_key" ON "WeeklyRunGuestAttempt"("tokenHash");

-- CreateIndex
CREATE INDEX "WeeklyRunGuestAttempt_email_createdAt_idx" ON "WeeklyRunGuestAttempt"("email", "createdAt");

-- CreateIndex
CREATE INDEX "WeeklyRunGuestAttempt_linkId_createdAt_idx" ON "WeeklyRunGuestAttempt"("linkId", "createdAt");

-- AddForeignKey
ALTER TABLE "WeeklyRunGuest" ADD CONSTRAINT "WeeklyRunGuest_activityEventId_fkey" FOREIGN KEY ("activityEventId") REFERENCES "ActivityEvent"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "WeeklyRunGuestAttempt" ADD CONSTRAINT "WeeklyRunGuestAttempt_activityEventId_fkey" FOREIGN KEY ("activityEventId") REFERENCES "ActivityEvent"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "WeeklyRunGuestAttempt" ADD CONSTRAINT "WeeklyRunGuestAttempt_guestId_fkey" FOREIGN KEY ("guestId") REFERENCES "WeeklyRunGuest"("id") ON DELETE CASCADE ON UPDATE CASCADE;


COMMIT;
