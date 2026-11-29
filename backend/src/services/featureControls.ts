import type { Prisma, PrismaClient } from "@prisma/client";

export const REWARDS_CENTER_FEATURE_CONTROL = "rewards_center_enabled";

export const PAYWALL_FEATURE_CONTROL = "paywall_enabled";

type DatabaseClient = PrismaClient | Prisma.TransactionClient;

export async function isPaywallEnabled(prisma: DatabaseClient): Promise<boolean> {
  const control = await prisma.featureControl.findUnique({
    where: { key: PAYWALL_FEATURE_CONTROL },
    select: { enabled: true },
  });
  return control?.enabled ?? false;
}

export async function featureControlSummary(prisma: DatabaseClient) {
  const [paywallEnabled, rewardsCenter] = await Promise.all([
    isPaywallEnabled(prisma),
    prisma.featureControl.findUnique({ where: { key: REWARDS_CENTER_FEATURE_CONTROL }, select: { enabled: true } }),
  ]);
  return { paywallEnabled, rewardsCenterEnabled: rewardsCenter?.enabled ?? false };
}
