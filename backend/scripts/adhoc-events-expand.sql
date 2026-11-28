-- Run before the candidate revision. Safe while the old server still serves.
BEGIN;
ALTER TABLE "ActivityEvent" ADD COLUMN IF NOT EXISTS "kind" TEXT NOT NULL DEFAULT 'scheduled';
ALTER TABLE "ActivityEvent" ADD COLUMN IF NOT EXISTS "closedAt" TIMESTAMP(3);
ALTER TABLE "ActivityEvent" ADD COLUMN IF NOT EXISTS "activeAdhocCreatorId" TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS "ActivityEvent_activeAdhocCreatorId_key" ON "ActivityEvent"("activeAdhocCreatorId");
ALTER TABLE "Invitation" ADD COLUMN IF NOT EXISTS "shareToken" TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS "Invitation_shareToken_key" ON "Invitation"("shareToken");
-- New code projects these values from the parent. Old code continues to supply them.
ALTER TABLE "LiveGroupSession" ALTER COLUMN "creatorUserId" DROP NOT NULL;
ALTER TABLE "LiveGroupSession" ALTER COLUMN "inviteTokenHash" DROP NOT NULL;
COMMIT;
