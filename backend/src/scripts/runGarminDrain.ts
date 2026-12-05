// Scheduled Cloud Run Job: no HTTP route, no Scheduler shared-secret headers.
import { garminConfig } from "../services/garmin/production.js";
import { GarminDeliveryService } from "../services/garmin/delivery.js";
import { getPrismaClient } from "../services/prisma.js";
const db = getPrismaClient();
try {
  const config = garminConfig();
  if (!config?.importEnabled) throw new Error("garmin_import_unavailable");
  const scanned = await new GarminDeliveryService(db, config).process();
  console.info(JSON.stringify({ event: "garmin_drain_result", schema_version: 1, result: "completed", scanned }));
} catch {
  console.warn(JSON.stringify({ event: "garmin_drain_result", schema_version: 1, result: "configuration_or_processing_failed" }));
  process.exitCode = 1;
} finally { await db.$disconnect(); }
