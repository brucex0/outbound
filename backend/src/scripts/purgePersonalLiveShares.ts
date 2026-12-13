import { Prisma } from "@prisma/client";
import { getPrismaClient } from "../services/prisma.js";
import { personalLiveSharePurgeWhere, purgePersonalLiveShares } from "../services/personalLiveShareRetention.js";

const db = getPrismaClient();
try {
  const args = process.argv.slice(2);
  if (args.length > 1 || args.some(arg => arg !== "--dry-run")) {
    console.error(JSON.stringify({ operation: "personal_live_share_purge", status: "failed", category: "invalid_arguments" }));
    process.exitCode = 1;
  } else {
    const dryRun = args.includes("--dry-run");
    const now = new Date();
    const count = dryRun ? await db.safetyLiveShare.count({ where: personalLiveSharePurgeWhere(now) })
      : (await purgePersonalLiveShares(db, now)).count;
    console.info(JSON.stringify({ operation: "personal_live_share_purge", status: "ok", dryRun, ...(dryRun ? { eligibleShares: count } : { purgedShares: count }) }));
  }
} catch (error) {
  // Prisma messages can contain queries or connection details; emit technical codes only.
  console.error(JSON.stringify({ operation: "personal_live_share_purge", status: "failed",
    category: error instanceof Prisma.PrismaClientKnownRequestError ? "database_request" : "database_unavailable",
    ...(error instanceof Prisma.PrismaClientKnownRequestError ? { code: error.code } : {}) }));
  process.exitCode = 1;
} finally {
  await db.$disconnect();
}
