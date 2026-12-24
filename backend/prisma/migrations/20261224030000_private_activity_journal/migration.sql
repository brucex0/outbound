CREATE TABLE "ActivityJournal" (
    "activityId" TEXT NOT NULL,
    "revision" INTEGER NOT NULL,
    "mutationId" UUID NOT NULL,
    "note" TEXT NOT NULL,
    "tags" TEXT[] NOT NULL,
    CONSTRAINT "ActivityJournal_pkey" PRIMARY KEY ("activityId"),
    CONSTRAINT "ActivityJournal_positive_revision" CHECK ("revision" > 0),
    CONSTRAINT "ActivityJournal_activityId_fkey" FOREIGN KEY ("activityId") REFERENCES "Activity"("id") ON DELETE CASCADE ON UPDATE CASCADE
);
