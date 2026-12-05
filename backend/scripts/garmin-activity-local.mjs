// Standalone isolated fixture only; never imports production index or credentials.
import EmbeddedPostgres from "embedded-postgres";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { serve } from "@hono/node-server";

if (process.env.NODE_ENV === "production" || process.env.K_SERVICE || process.env.DATABASE_URL) throw new Error("Local fixture refuses production or an existing DATABASE_URL");
const providerFile = process.argv[2];
if (!providerFile) throw new Error("Usage: node backend/scripts/garmin-activity-local.mjs /private/path/sample.json");
const payload = JSON.parse(readFileSync(providerFile, "utf8"));
const providerUserId = payload.activities?.[0]?.userId;
if (typeof providerUserId !== "string") throw new Error("Expected official activities push envelope");
const backendDir = resolve(fileURLToPath(new URL("..", import.meta.url)));
const localDir = mkdtempSync(join(tmpdir(), "plainstride-garmin-activity-"));
const password = randomBytes(24).toString("hex");
process.env.DATABASE_URL = `postgresql://fixture:${password}@127.0.0.1:54339/garmin_fixture?schema=public`;
const postgres = new EmbeddedPostgres({ databaseDir: join(localDir, "postgres"), user: "fixture", password, port: 54339, persistent: false, onLog: () => {}, onError: () => console.warn("[garmin-local] database operation failed") });
await postgres.initialise();
await postgres.start();
const client = postgres.getPgClient("postgres", "127.0.0.1");
await client.connect(); await client.query('CREATE DATABASE "garmin_fixture"'); await client.end();
const push = spawnSync(join(backendDir, "node_modules/.bin/prisma"), ["db", "push", "--skip-generate"], { cwd: backendDir, env: process.env, encoding: "utf8" });
if (push.status !== 0) { await postgres.stop(); throw new Error("Local fixture schema setup failed"); }
const { getPrismaClient } = await import("../dist/services/prisma.js");
const { importGarminPush } = await import("../dist/services/garmin/activityImport.js");
const { createGarminActivityLocalApp } = await import("../dist/services/garmin/activityLocalApp.js");
const prisma = getPrismaClient();
const userId = "garmin-activity-local-fixture";
await prisma.user.create({ data: { id: userId, username: "garmin-fixture", displayName: "Garmin Fixture", calendarTimeZone: "UTC" } });
try { await importGarminPush(prisma, userId, providerUserId, payload); }
catch {
  // Never let an uncaught Prisma validation error print activity arguments.
  await prisma.$disconnect(); await postgres.stop();
  throw new Error("Local sample import failed; check the documented summary contract");
}
const token = randomBytes(32).toString("hex");
writeFileSync(join(localDir, "session.token"), token, { mode: 0o600 });
const server = serve({ fetch: createGarminActivityLocalApp(prisma, token, userId, providerUserId).fetch, hostname: "127.0.0.1", port: 8788 });
console.info(`Garmin fixture ready at http://127.0.0.1:8788; private token: ${join(localDir, "session.token")}`);
console.info("Sample imported into isolated ephemeral canonical Activity database. Stop to discard; no production credentials loaded.");
const stop = async () => { server.close(); await prisma.$disconnect(); await postgres.stop(); process.exit(0); };
process.on("SIGINT", stop); process.on("SIGTERM", stop);
