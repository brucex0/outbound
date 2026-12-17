-- CreateTable
CREATE TABLE "RaceCourse" (
    "id" TEXT NOT NULL,
    "publishedRevisionId" TEXT,
    "withdrawnAt" TIMESTAMP(3),

    CONSTRAINT "RaceCourse_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "RaceCourseRevision" (
    "id" TEXT NOT NULL,
    "courseId" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "activityType" TEXT NOT NULL DEFAULT 'running',
    "year" INTEGER NOT NULL,
    "distanceCategory" TEXT NOT NULL,
    "city" TEXT NOT NULL,
    "searchText" TEXT NOT NULL,
    "distanceM" DOUBLE PRECISION,
    "startLatitude" DOUBLE PRECISION,
    "startLongitude" DOUBLE PRECISION,
    "document" JSONB NOT NULL,
    "summary" JSONB NOT NULL,
    "artifactHash" TEXT,
    "state" TEXT NOT NULL DEFAULT 'collected',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "publishedAt" TIMESTAMP(3),
    "withdrawnAt" TIMESTAMP(3),

    CONSTRAINT "RaceCourseRevision_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "RaceCourseBookmark" (
    "userId" TEXT NOT NULL,
    "courseId" TEXT NOT NULL,
    "revisionId" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "RaceCourseBookmark_pkey" PRIMARY KEY ("userId","courseId")
);

-- CreateIndex
CREATE INDEX "RaceCourseRevision_state_courseId_idx" ON "RaceCourseRevision"("state", "courseId");

-- CreateIndex
CREATE UNIQUE INDEX "RaceCourseRevision_courseId_id_key" ON "RaceCourseRevision"("courseId", "id");

-- AddForeignKey
ALTER TABLE "RaceCourseRevision" ADD CONSTRAINT "RaceCourseRevision_courseId_fkey" FOREIGN KEY ("courseId") REFERENCES "RaceCourse"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RaceCourseBookmark" ADD CONSTRAINT "RaceCourseBookmark_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RaceCourseBookmark" ADD CONSTRAINT "RaceCourseBookmark_courseId_fkey" FOREIGN KEY ("courseId") REFERENCES "RaceCourse"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RaceCourseBookmark" ADD CONSTRAINT "RaceCourseBookmark_courseId_revisionId_fkey" FOREIGN KEY ("courseId", "revisionId") REFERENCES "RaceCourseRevision"("courseId", "id") ON DELETE CASCADE ON UPDATE CASCADE;
