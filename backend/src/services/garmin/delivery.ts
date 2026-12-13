import { timingSafeEqual, createHash, randomUUID } from "node:crypto";
import { z } from "zod";
import type { PrismaClient } from "@prisma/client";
import { GarminCipher, garminUserAllowed, type GarminConfig } from "./production.js";
import { garminActivityDetailsEnvelope, garminActivityEnvelope, garminReceiptSummary, normalizeGarminPush, persistGarminRows } from "./activityImport.js";
import { lockPlanningUser } from "../planning/persistence.js";

// Only a trusted source-filtering gateway may set this header. The gateway must
// replace incoming copies and reject sources outside Garmin's documented CIDRs.
// Never derive trust from X-Forwarded-For or any caller-supplied source address.
export function trustedGarminIngress(header: string | undefined, secret = process.env.GARMIN_INGRESS_SECRET): boolean {
  if (!secret || secret.length < 32 || !header || header.length > 1024) return false;
  const a = Buffer.from(header), b = Buffer.from(secret);
  return a.length === b.length && timingSafeEqual(a, b);
}
const permissionChanges = z.object({ userPermissionsChange: z.array(z.object({ userId: z.string().min(1).max(256), summaryId: z.union([z.string().min(1).max(256), z.number().int().nonnegative().max(Number.MAX_SAFE_INTEGER)]), permissions: z.array(z.string().max(100)).max(32) })).min(1).max(100) });
const revocations = z.object({ deregistrations: z.array(z.object({ userId: z.string().min(1).max(256) })).min(1).max(100) });
// Derive diagnostic paths from our schemas, never from arbitrary vendor keys.
// Array positions, values, issue messages and unrecognized keys are omitted.
function diagnosticType(value: unknown): string {
  if (value === null) return "null";
  if (Array.isArray(value)) return "array";
  if (typeof value === "number") return Number.isFinite(value) ? (Number.isInteger(value) ? "integer" : "float") : "nonfinite_number";
  return typeof value;
}
const diagnosticParsedTypes = new Set<string>(Object.values(z.ZodParsedType));
function diagnosticParsedType(value: string): string {
  return diagnosticParsedTypes.has(value) ? value : "unknown";
}
export function garminValidationIssues(error: z.ZodError, payload?: unknown) {
  const roots: Record<string, z.ZodTypeAny> = {
    ...garminActivityEnvelope.shape,
    ...garminActivityDetailsEnvelope.shape,
    manuallyUpdatedActivities: garminActivityEnvelope.shape.activities,
    ...permissionChanges.shape,
    ...revocations.shape,
  };
  return error.issues.slice(0, 20).map(issue => {
    let schema: z.ZodTypeAny = z.object(roots);
    let field = "$";
    for (const part of issue.path) {
      while (schema instanceof z.ZodEffects) schema = schema.innerType();
      if (schema instanceof z.ZodArray && typeof part === "number") {
        field += "[]";
        schema = schema.element;
      } else if (schema instanceof z.ZodObject && typeof part === "string" && Object.hasOwn(schema.shape, part)) {
        field += `.${part}`;
        schema = schema.shape[part];
      } else break;
    }
    let durationFields: Record<string, { present: boolean; type: string }> | undefined;
    // Inspect only fixed duration candidates in the exact offending summary.
    // Never enumerate raw keys or include any duration value in diagnostics.
    if ((field === "$.activities[].durationInSeconds" || field === "$.manuallyUpdatedActivities[].durationInSeconds") && issue.path.length === 3) {
      const [feed, index] = issue.path;
      if (typeof payload === "object" && payload !== null && typeof feed === "string" && typeof index === "number") {
        const summaries = (payload as Record<string, unknown>)[feed];
        const item = Array.isArray(summaries) ? summaries[index] : undefined;
        if (typeof item === "object" && item !== null && !Array.isArray(item)) {
          durationFields = Object.fromEntries(["durationInSeconds", "elapsedTimeInSeconds", "movingDurationInSeconds", "timerDurationInSeconds", "clockDurationInSeconds"].map(name => [name, {
            present: Object.hasOwn(item, name), type: diagnosticType((item as Record<string, unknown>)[name]),
          }]));
        }
      }
    }
    return { field, code: Object.hasOwn(z.ZodIssueCode, issue.code) ? issue.code : "unknown",
      ...(issue.code === "invalid_type" ? { expected: diagnosticParsedType(issue.expected), received: diagnosticParsedType(issue.received) } : {}),
      ...(durationFields ? { durationFields } : {}),
    };
  });
}
type IgnoredActivityReason = "manual_update_disabled" | "missing_duration";
export function normalizeGarminDeliveryEnvelope(payload: unknown, allowCanaryFeeds = false, allowDetails = false, allowGeneralDetails = false) {
  if (((allowCanaryFeeds && allowDetails) || allowGeneralDetails) && typeof payload === "object" && payload !== null && "activityDetails" in payload) {
    const parsed = garminActivityDetailsEnvelope.strict().parse(payload);
    return { activities: parsed.activityDetails.map(item => ({ ...item.summary,
      userId: item.userId, summaryId: item.summaryId, activityId: item.activityId })), ignoredReasons: [] as IgnoredActivityReason[] };
  }
  const manual = typeof payload === "object" && payload !== null && "manuallyUpdatedActivities" in payload;
  const feed = manual ? "manuallyUpdatedActivities" : "activities";
  // Validate every selected field in every sibling before any receipt is written.
  // Strict envelopes prevent an unrelated/unknown feed being acknowledged.
  const parsed = z.object({ [feed]: z.array(garminReceiptSummary).min(1).max(100) }).strict().parse(payload);
  const activities: z.infer<typeof garminActivityEnvelope>["activities"] = [];
  const ignoredReasons = new Set<IgnoredActivityReason>();
  for (const item of parsed[feed]) {
    if (manual && !allowCanaryFeeds) ignoredReasons.add("manual_update_disabled");
    else if (item.durationInSeconds === undefined) ignoredReasons.add("missing_duration");
    else {
      // Only importable standard summaries need a canonical shared identity.
      if (allowGeneralDetails && !manual && item.activityId === undefined) throw new Error("garmin_activity_id_required");
      activities.push({ ...item, durationInSeconds: item.durationInSeconds });
    }
  }
  return { activities, ignoredReasons: [...ignoredReasons] };
}
export class GarminDeliveryService {
  private cipher: GarminCipher;
  constructor(private db: PrismaClient, private config: GarminConfig) { this.cipher = new GarminCipher(config.key); }
  async receive(payload: unknown, kind: "activities" | "deregistrations" | "userPermissionsChange") {
    if (kind === "activities" && !this.config.importEnabled) throw new Error("garmin_import_disabled");
    const groups = new Map<string, unknown[]>();
    let ignoredReasons: IgnoredActivityReason[] = [];
    if (kind === "activities") {
      const normalized = normalizeGarminDeliveryEnvelope(payload, this.config.productionCanaryImportEnabled, this.config.productionCanaryDetailsEnabled, this.config.importEnabled && this.config.generalDetailsEnabled);
      for (const item of normalized.activities) groups.set(item.userId, [...(groups.get(item.userId) ?? []), item]);
      ignoredReasons = normalized.ignoredReasons;
    } else if (kind === "userPermissionsChange") {
      for (const item of permissionChanges.parse(payload).userPermissionsChange) groups.set(item.userId, [...(groups.get(item.userId) ?? []), item]);
    } else {
      for (const item of revocations.parse(payload).deregistrations) groups.set(item.userId, [item]);
    }
    // Persist before acknowledging. No health calculations or network calls in
    // the receiving request. An identical retry creates no extra processing.
    if (groups.size) await this.db.$transaction(async tx => {
      for (const [providerId, items] of [...groups].sort(([a], [b]) => a.localeCompare(b))) {
        let link = await tx.garminConnection.findUnique({ where: { providerHash: this.cipher.hash(`provider:${providerId}`) } });
        if (!link || !garminUserAllowed(this.config, link.userId) || (kind === "activities" && !link.active)) continue; // Unknown/disconnected providers need no retained health payload.
        await lockPlanningUser(tx, link.userId);
        link = await tx.garminConnection.findUnique({ where: { userId: link.userId } });
        if (!link?.encryptedLink || (kind === "activities" && !link.active)) continue;
        const verified = this.cipher.open<{ permissions: string[] }>(link.encryptedLink, `connection:${link.userId}`);
        if (kind === "activities" && !verified.permissions.includes("ACTIVITY_EXPORT")) continue;
        if (kind === "userPermissionsChange") {
          // Notifications have no authoritative monotonic timestamp. Only
          // remove grants; a stale/reordered grant must never resume imports.
          // Regaining permission requires a fresh OAuth/provider verification.
          const changes = items as { permissions: string[] }[];
          const next = { ...verified, permissions: verified.permissions.filter(permission => changes.every(change => change.permissions.includes(permission))) };
          await tx.garminConnection.update({ where: { userId: link.userId }, data: { encryptedLink: this.cipher.seal(next, `connection:${link.userId}`) } });
          if (!next.permissions.includes("ACTIVITY_EXPORT")) await tx.garminDelivery.updateMany({ where: { userId: link.userId, status: "pending" }, data: { status: "permission_removed", encryptedPayload: null, processedAt: new Date() } });
          continue;
        }
        if (kind === "deregistrations") {
          // Security-only mutation at receipt: stop future processing before
          // acknowledging remote consent removal; no health processing here.
          await tx.garminOAuthState.deleteMany({ where: { userId: link.userId } });
          await tx.garminConnection.update({ where: { userId: link.userId }, data: { active: false,
            encryptedLink: null, providerHash: null, generation: randomUUID() } });
          await tx.garminDelivery.updateMany({ where: { userId: link.userId, status: { in: ["pending", "revocation"] } }, data: { status: "discarded", encryptedPayload: null, processedAt: new Date() } });
          continue;
        }
        const content = { [kind]: items };
        const id = this.cipher.hash(JSON.stringify([kind, link.userId, link.generation, content]));
        await tx.garminDelivery.upsert({ where: { id }, create: { id, userId: link.userId, generation: link.generation,
          status: "pending", encryptedPayload: this.cipher.seal(content, `delivery:${id}`) }, update: {} });
      }
    });
    this.emit("accepted");
    // Bounded result categories only; no provider identity or health metrics.
    for (const reason of ignoredReasons) this.emit(reason);
  }
  async process(limit = 20) {
    if (!this.config.importEnabled) throw new Error("garmin_import_disabled");
    const scope = this.config.canaryUserIds?.length ? { userId: { in: this.config.canaryUserIds } } : {};
    if (this.config.productionCanaryImportEnabled && this.config.canaryUserIds?.length !== 1) throw new Error("garmin_canary_configuration_invalid");
    await this.db.garminOAuthState.deleteMany({ where: { ...scope, expiresAt: { lte: new Date() } } });
    const retentionCutoff = new Date(Date.now() - 7 * 86400_000);
    await this.db.garminDelivery.updateMany({ where: { ...scope, receivedAt: { lt: retentionCutoff }, encryptedPayload: { not: null } }, data: { encryptedPayload: null, status: "expired", processedAt: new Date() } });
    await this.db.garminDelivery.deleteMany({ where: { ...scope, processedAt: { lt: new Date(Date.now() - 30 * 86400_000) } } });
    const candidates = await this.db.garminDelivery.findMany({ where: { ...scope, status: { in: ["pending", "revocation"] } }, orderBy: { receivedAt: "asc" }, take: limit });
    for (const candidate of candidates) {
      try {
      await this.db.$transaction(async tx => {
        await lockPlanningUser(tx, candidate.userId);
        const item = await tx.garminDelivery.findUnique({ where: { id: candidate.id } });
        if (!item || !["pending", "revocation"].includes(item.status)) return;
        const link = await tx.garminConnection.findUnique({ where: { userId: item.userId } });
        let status = "discarded";
        if (garminUserAllowed(this.config, item.userId) && link?.active && link.generation === item.generation && item.encryptedPayload && link.encryptedLink) {
          if (item.status === "revocation") {
            await tx.garminOAuthState.deleteMany({ where: { userId: item.userId } });
            await tx.garminConnection.update({ where: { userId: item.userId }, data: { active: false, encryptedLink: null, providerHash: null, generation: createHash("sha256").update(item.id).digest("hex") } });
            status = "revoked";
          } else {
            const provider = this.cipher.open<{ providerUserId: string; permissions: string[] }>(link.encryptedLink, `connection:${item.userId}`);
            if (!provider.permissions.includes("ACTIVITY_EXPORT")) {
              await tx.garminDelivery.update({ where: { id: item.id }, data: { status: "permission_removed", encryptedPayload: null, processedAt: new Date() } });
              return;
            }
            const payload = this.cipher.open(item.encryptedPayload, `delivery:${item.id}`);
            const rows = normalizeGarminPush(payload, provider.providerUserId, item.receivedAt);
            // Details require stable activityId; summary-only identities cannot
            // be heuristically reconciled with a later distinct activityId.
            // HealthKit duplicates lack verified shared IDs. Quarantine the
            // candidate if an existing indirect Garmin record has the same
            // exact instant. Similarity never creates an automatic association.
            const conflict = await tx.activity.findFirst({ where: { userId: item.userId, deletedAt: null,
              startedAt: { in: rows.flatMap(row => row ? [row.startedAt] : []) }, clientData: { path: ["source", "kind"], equals: "garminViaHealth" } }, select: { id: true } });
            if (conflict) { status = "conflict"; }
            else {
              const results = await persistGarminRows(tx, item.userId, rows, true);
              if (results.some(result => result.status === "created")) await tx.garminConnection.update({ where: { userId: item.userId }, data: { lastImportedAt: new Date() } });
              status = "processed";
            }
          }
        }
        // Do not retain raw health deliveries after terminal processing.
        await tx.garminDelivery.update({ where: { id: item.id }, data: { status, encryptedPayload: null, processedAt: new Date() } });
        this.emit(status);
      }, { timeout: 25_000 });
      } catch (error) {
        // Invalid authenticated ciphertext/schema is terminal. Database failures
        // remain retryable; quarantined poison cannot monopolize the FIFO.
        const retryable = typeof error === "object" && error !== null && ("code" in error || "clientVersion" in error);
        if (!retryable) await this.db.garminDelivery.updateMany({ where: { id: candidate.id, status: "pending" }, data: { status: "invalid_payload", encryptedPayload: null, processedAt: new Date() } });
        console.warn("[garmin] operation failed", { operation: "process_delivery", category: "persistence_or_normalization" });
        this.emit("processing_failed");
      }
    }
    return candidates.length;
  }
  private emit(result: string) { console.info(JSON.stringify({ event: "garmin_import_result", schema_version: 1, result })); }
}
