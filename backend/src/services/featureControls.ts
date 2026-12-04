import type { Prisma, PrismaClient } from "@prisma/client";

export const REWARDS_CENTER_FEATURE_CONTROL = "rewards_center_enabled";

export const MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL = "map_first_route_finder_enabled";

export const PUBLIC_ROUTES_FEATURE_CONTROL = "public_routes_enabled";

export const PAYWALL_FEATURE_CONTROL = "paywall_enabled";

type DatabaseClient = PrismaClient | Prisma.TransactionClient;

export async function isPaywallEnabled(prisma: DatabaseClient): Promise<boolean> {
  const control = await prisma.featureControl.findUnique({
    where: { key: PAYWALL_FEATURE_CONTROL },
    select: { enabled: true },
  });
  return control?.enabled ?? false;
}

export async function isPublicRoutesEnabled(prisma: DatabaseClient): Promise<boolean> {
  const control = await prisma.featureControl.findUnique({
    where: { key: PUBLIC_ROUTES_FEATURE_CONTROL },
    select: { enabled: true },
  });
  return control?.enabled ?? false;
}

// Account previews are independent of the global rollout and never alter its admin summary.
// Read the deployment setting per request so missing/empty settings grant no preview.
export async function isPublicRoutesEnabledForUser(prisma: DatabaseClient, userId: string): Promise<boolean> {
  const previewUserIds = (process.env.PUBLIC_ROUTE_PREVIEW_USER_IDS ?? "")
    .split(",").map(value => value.trim()).filter(Boolean);
  if (userId && previewUserIds.includes(userId)) return true;
  return isPublicRoutesEnabled(prisma);
}

export async function isMapFirstRouteFinderEnabled(prisma: DatabaseClient): Promise<boolean> {
  const control = await prisma.featureControl.findUnique({
    where: { key: MAP_FIRST_ROUTE_FINDER_FEATURE_CONTROL },
    select: { enabled: true },
  });
  return control?.enabled ?? false;
}

// This preview setting is deliberately separate from Public routes access.
export async function isMapFirstRouteFinderEnabledForUser(prisma: DatabaseClient, userId: string): Promise<boolean> {
  const previewUserIds = (process.env.MAP_FIRST_ROUTE_FINDER_PREVIEW_USER_IDS ?? "")
    .split(",").map(value => value.trim()).filter(Boolean);
  if (userId && previewUserIds.includes(userId)) return true;
  return isMapFirstRouteFinderEnabled(prisma);
}

export async function featureControlSummary(prisma: DatabaseClient) {
  const [paywallEnabled, rewardsCenter, publicRoutesEnabled, mapFirstRouteFinderEnabled] = await Promise.all([
    isPaywallEnabled(prisma),
    // Each rollout has an independent authoritative database value.
    prisma.featureControl.findUnique({ where: { key: REWARDS_CENTER_FEATURE_CONTROL }, select: { enabled: true } }),
    isPublicRoutesEnabled(prisma),
    isMapFirstRouteFinderEnabled(prisma),
  ]);
  return { paywallEnabled, rewardsCenterEnabled: rewardsCenter?.enabled ?? false, publicRoutesEnabled, mapFirstRouteFinderEnabled };
}
