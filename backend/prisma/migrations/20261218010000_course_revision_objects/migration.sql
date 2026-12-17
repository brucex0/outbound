-- Unpublished race catalog replacement ONLY. Community/user/activity tables are untouched.
-- Explicit reset/reimport required; see docs/race-course-catalog.md.
BEGIN;

DROP TABLE IF EXISTS "RaceCourseBookmark", "RaceCourseYearAssociation", "RaceCourseYear", "RaceCourseRevision", "RaceCourse" CASCADE;

CREATE TABLE "RaceCourse" (
    "id" TEXT NOT NULL,
    "distanceCategory" TEXT NOT NULL,
    "withdrawnAt" TIMESTAMP(3),

    CONSTRAINT "RaceCourse_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "RaceCourseRevision" (
    "id" TEXT NOT NULL,
    "courseId" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "activityType" TEXT NOT NULL DEFAULT 'running',
    "distanceCategory" TEXT NOT NULL,
    "city" TEXT NOT NULL,
    "searchText" TEXT NOT NULL,
    "distanceM" DOUBLE PRECISION,
    "startLatitude" DOUBLE PRECISION,
    "startLongitude" DOUBLE PRECISION,
    "document" JSONB NOT NULL,
    "summary" JSONB NOT NULL,
    "state" TEXT NOT NULL DEFAULT 'collected',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "publishedAt" TIMESTAMP(3),
    "withdrawnAt" TIMESTAMP(3),

    CONSTRAINT "RaceCourseRevision_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "RaceCourseYear" (
    "id" TEXT NOT NULL,
    "courseId" TEXT NOT NULL,
    "year" INTEGER NOT NULL,
    "publishedAssociationId" TEXT,
    "withdrawnAt" TIMESTAMP(3),

    CONSTRAINT "RaceCourseYear_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "RaceCourseYearAssociation" (
    "id" TEXT NOT NULL,
    "courseId" TEXT NOT NULL,
    "yearId" TEXT NOT NULL,
    "revisionId" TEXT NOT NULL,
    "evidence" JSONB NOT NULL,
    "state" TEXT NOT NULL DEFAULT 'collected',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "publishedAt" TIMESTAMP(3),
    "withdrawnAt" TIMESTAMP(3),

    CONSTRAINT "RaceCourseYearAssociation_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "RaceCourseBookmark" (
    "userId" TEXT NOT NULL,
    "yearId" TEXT NOT NULL,
    "revisionId" TEXT NOT NULL,
    "associationId" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "RaceCourseBookmark_pkey" PRIMARY KEY ("userId","yearId")
);

CREATE INDEX "RaceCourseRevision_state_courseId_idx" ON "RaceCourseRevision"("state", "courseId");

CREATE UNIQUE INDEX "RaceCourseRevision_courseId_id_key" ON "RaceCourseRevision"("courseId", "id");

CREATE UNIQUE INDEX "RaceCourseYear_courseId_year_key" ON "RaceCourseYear"("courseId", "year");

CREATE UNIQUE INDEX "RaceCourseYear_courseId_id_key" ON "RaceCourseYear"("courseId", "id");

CREATE INDEX "RaceCourseYearAssociation_yearId_revisionId_state_idx" ON "RaceCourseYearAssociation"("yearId", "revisionId", "state");

CREATE UNIQUE INDEX "RaceCourseYearAssociation_yearId_revisionId_id_key" ON "RaceCourseYearAssociation"("yearId", "revisionId", "id");

ALTER TABLE "RaceCourseRevision" ADD CONSTRAINT "RaceCourseRevision_courseId_fkey" FOREIGN KEY ("courseId") REFERENCES "RaceCourse"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "RaceCourseYear" ADD CONSTRAINT "RaceCourseYear_courseId_fkey" FOREIGN KEY ("courseId") REFERENCES "RaceCourse"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "RaceCourseYearAssociation" ADD CONSTRAINT "RaceCourseYearAssociation_courseId_yearId_fkey" FOREIGN KEY ("courseId", "yearId") REFERENCES "RaceCourseYear"("courseId", "id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "RaceCourseYearAssociation" ADD CONSTRAINT "RaceCourseYearAssociation_courseId_revisionId_fkey" FOREIGN KEY ("courseId", "revisionId") REFERENCES "RaceCourseRevision"("courseId", "id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "RaceCourseBookmark" ADD CONSTRAINT "RaceCourseBookmark_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "RaceCourseBookmark" ADD CONSTRAINT "RaceCourseBookmark_yearId_fkey" FOREIGN KEY ("yearId") REFERENCES "RaceCourseYear"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "RaceCourseBookmark" ADD CONSTRAINT "RaceCourseBookmark_yearId_revisionId_associationId_fkey" FOREIGN KEY ("yearId", "revisionId", "associationId") REFERENCES "RaceCourseYearAssociation"("yearId", "revisionId", "id") ON DELETE CASCADE ON UPDATE CASCADE;

COMMIT;
