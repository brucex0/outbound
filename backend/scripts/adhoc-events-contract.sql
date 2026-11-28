-- Run only after all serving traffic uses event-owned code. Personal activities,
-- plans, ActivityEvents, event-backed sessions and result rows are never deleted.
BEGIN;
DELETE FROM "LiveGroupSession" WHERE "activityEventId" IS NULL;
ALTER TABLE "LiveGroupSession" ALTER COLUMN "activityEventId" SET NOT NULL;
ALTER TABLE "LiveGroupSession" DROP COLUMN IF EXISTS "creatorUserId";
ALTER TABLE "LiveGroupSession" DROP COLUMN IF EXISTS "inviteTokenHash";
ALTER TABLE "LiveGroupSession" DROP COLUMN IF EXISTS "kind";
ALTER TABLE "LiveGroupSession" DROP COLUMN IF EXISTS "title";
ALTER TABLE "LiveGroupSession" DROP COLUMN IF EXISTS "sport";
COMMIT;
