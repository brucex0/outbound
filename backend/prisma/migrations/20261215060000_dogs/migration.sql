CREATE TABLE "Dog" (
    "id" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    "archivedAt" TIMESTAMP(3),
    CONSTRAINT "Dog_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "Dog_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE TABLE "ActivityDog" (
    "activityId" TEXT NOT NULL,
    "dogId" TEXT NOT NULL,
    "nameAtTime" TEXT NOT NULL,
    CONSTRAINT "ActivityDog_pkey" PRIMARY KEY ("activityId", "dogId"),
    CONSTRAINT "ActivityDog_activityId_fkey" FOREIGN KEY ("activityId") REFERENCES "Activity"("id") ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT "ActivityDog_dogId_fkey" FOREIGN KEY ("dogId") REFERENCES "Dog"("id") ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE INDEX "Dog_ownerId_archivedAt_idx" ON "Dog"("ownerId", "archivedAt");
CREATE INDEX "ActivityDog_dogId_idx" ON "ActivityDog"("dogId");
