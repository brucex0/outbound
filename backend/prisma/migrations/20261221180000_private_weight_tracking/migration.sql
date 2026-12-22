CREATE TABLE "WeighIn" (
    "userId" TEXT NOT NULL,
    "id" UUID NOT NULL,
    "measuredOn" DATE,
    "weightGrams" INTEGER,
    "revision" INTEGER NOT NULL DEFAULT 1,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "WeighIn_pkey" PRIMARY KEY ("userId", "id"),
    CONSTRAINT "WeighIn_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT "WeighIn_measurement" CHECK (
        ("measuredOn" IS NULL AND "weightGrams" IS NULL) OR
        ("measuredOn" IS NOT NULL AND "weightGrams" IS NOT NULL AND "weightGrams" BETWEEN 1 AND 1000000)
    ),
    CONSTRAINT "WeighIn_positive_revision" CHECK ("revision" > 0)
);

CREATE UNIQUE INDEX "WeighIn_userId_measuredOn_key" ON "WeighIn"("userId", "measuredOn");

CREATE TABLE "MeasurementPhoto" (
    "userId" TEXT NOT NULL,
    "id" UUID NOT NULL,
    "purpose" TEXT NOT NULL,
    "jpeg" BYTEA NOT NULL,
    "digest" TEXT NOT NULL,
    "expiresAt" TIMESTAMP(3),
    "weighInId" UUID,
    "activityId" TEXT,
    CONSTRAINT "MeasurementPhoto_pkey" PRIMARY KEY ("userId", "id"),
    CONSTRAINT "MeasurementPhoto_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT "MeasurementPhoto_userId_weighInId_fkey" FOREIGN KEY ("userId", "weighInId") REFERENCES "WeighIn"("userId", "id") ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT "MeasurementPhoto_activityId_fkey" FOREIGN KEY ("activityId") REFERENCES "Activity"("id") ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT "MeasurementPhoto_jpeg_size" CHECK (octet_length("jpeg") BETWEEN 1 AND 4194304),
    CONSTRAINT "MeasurementPhoto_binding" CHECK (
        ("purpose" IN ('scale_reading', 'equipment_display') AND "expiresAt" IS NOT NULL AND "weighInId" IS NULL AND "activityId" IS NULL) OR
        ("purpose" = 'scale_reading' AND "expiresAt" IS NULL AND "weighInId" IS NOT NULL AND "activityId" IS NULL) OR
        ("purpose" = 'equipment_display' AND "expiresAt" IS NULL AND "weighInId" IS NULL AND "activityId" IS NOT NULL)
    )
);

CREATE UNIQUE INDEX "MeasurementPhoto_userId_weighInId_key" ON "MeasurementPhoto"("userId", "weighInId");
CREATE UNIQUE INDEX "MeasurementPhoto_activityId_key" ON "MeasurementPhoto"("activityId");
CREATE INDEX "MeasurementPhoto_expiresAt_idx" ON "MeasurementPhoto"("expiresAt");
