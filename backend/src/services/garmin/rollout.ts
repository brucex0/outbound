/** Compatibility capability, never an authorization credential. */
export const GARMIN_IOS_CAPABILITY = "ios-summary-import-v1";
export const GARMIN_ANDROID_CAPABILITY = "android-summary-import-v1";
export function isGarminImportClient(capability: string | undefined): boolean {
  return capability === GARMIN_IOS_CAPABILITY || capability === GARMIN_ANDROID_CAPABILITY;
}

/** A canary exception is valid only for one exact, configured owner ID. */
export function isGarminCanaryOwner(enabled: boolean | undefined, userIds: string[] | undefined, userId: string): boolean {
  return enabled === true && userIds?.length === 1
    && /^[A-Za-z0-9_-]{1,128}$/.test(userIds[0]!) && userIds[0] === userId;
}

/** History reads must not depend on OAuth secrets, encryption keys or linkage. */
export function garminClientCanReadActivities(userId: string, capability: string | undefined): boolean {
  return isGarminImportClient(capability) || isGarminCanaryOwner(
    process.env.GARMIN_PRODUCTION_CANARY_IMPORT_ENABLED === "true",
    process.env.GARMIN_CANARY_USER_IDS?.split(","), userId,
  );
}
