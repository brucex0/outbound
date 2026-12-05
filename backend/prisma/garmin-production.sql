-- Additive-only deployment. No existing table rewrite/reset or seed operation.
BEGIN;
CREATE TABLE "GarminConnection" (
  "userId" TEXT PRIMARY KEY REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  "generation" TEXT NOT NULL,
  "providerHash" TEXT UNIQUE,
  "encryptedLink" TEXT,
  "active" BOOLEAN NOT NULL DEFAULT false,
  "lastImportedAt" TIMESTAMP(3),
  "updatedAt" TIMESTAMP(3) NOT NULL
);
CREATE TABLE "GarminOAuthState" (
  "stateHash" TEXT PRIMARY KEY,
  "userId" TEXT NOT NULL REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  "generation" TEXT NOT NULL,
  "encryptedVerifier" TEXT NOT NULL,
  "expiresAt" TIMESTAMP(3) NOT NULL
);
CREATE INDEX "GarminOAuthState_userId_idx" ON "GarminOAuthState"("userId");
CREATE INDEX "GarminOAuthState_expiresAt_idx" ON "GarminOAuthState"("expiresAt");
CREATE TABLE "GarminDelivery" (
  "id" TEXT PRIMARY KEY,
  "userId" TEXT NOT NULL REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  "generation" TEXT NOT NULL,
  "encryptedPayload" TEXT,
  "status" TEXT NOT NULL DEFAULT 'pending',
  "receivedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "processedAt" TIMESTAMP(3)
);
CREATE INDEX "GarminDelivery_status_receivedAt_idx" ON "GarminDelivery"("status", "receivedAt");
CREATE INDEX "GarminDelivery_userId_idx" ON "GarminDelivery"("userId");
COMMIT;
