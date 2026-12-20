BEGIN;

-- Native participant rows and their existing user, activity and recording links are preserved.
ALTER TABLE "ActivityEventParticipant"
    ALTER COLUMN "userId" DROP NOT NULL,
    ADD COLUMN "guestBrowserDigest" TEXT,
    ADD COLUMN "guestIndex" INTEGER,
    ADD COLUMN "guestRunner" JSONB,
    ADD COLUMN "weeklyGuestId" TEXT,
    ADD COLUMN "finishedAt" TIMESTAMP(3);

CREATE UNIQUE INDEX "ActivityEventParticipant_event_browser_index_key"
    ON "ActivityEventParticipant"("activityEventId", "guestBrowserDigest", "guestIndex");
CREATE UNIQUE INDEX "ActivityEventParticipant_weeklyGuestId_key"
    ON "ActivityEventParticipant"("weeklyGuestId");
ALTER TABLE "ActivityEventParticipant" ADD CONSTRAINT "ActivityEventParticipant_weeklyGuestId_fkey"
    FOREIGN KEY ("weeklyGuestId") REFERENCES "WeeklyRunGuest"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Existing email verification records keep their identity, receipt history and withdrawal state.
INSERT INTO "ActivityEventParticipant"
    ("id", "activityEventId", "weeklyGuestId", "status", "attendanceMode", "joinedAt", "createdAt", "updatedAt")
SELECT 'weekly_guest:' || "id", "activityEventId", "id",
       CASE WHEN "withdrawnAt" IS NULL THEN 'going' ELSE 'left' END,
       'in_person', "confirmedAt", "confirmedAt", COALESCE("withdrawnAt", "confirmedAt")
FROM "WeeklyRunGuest";

CREATE TABLE "RunBoardSignup" (
    "id" TEXT NOT NULL,
    "activityEventId" TEXT NOT NULL,
    "browserDigest" TEXT NOT NULL,
    "revision" INTEGER NOT NULL DEFAULT 0,
    "claimHash" TEXT,
    "claimExpiresAt" TIMESTAMP(3),
    "claimInvitationId" TEXT,
    "claimStartsAt" TIMESTAMP(3),
    "revokedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "RunBoardSignup_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "RunBoardSignup_activityEventId_fkey" FOREIGN KEY ("activityEventId") REFERENCES "ActivityEvent"("id") ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE UNIQUE INDEX "RunBoardSignup_activityEventId_browserDigest_key" ON "RunBoardSignup"("activityEventId", "browserDigest");
CREATE UNIQUE INDEX "RunBoardSignup_claimHash_key" ON "RunBoardSignup"("claimHash");

COMMIT;
