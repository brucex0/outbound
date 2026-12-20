// Populate only after Tencent approves Plainstride's mobile app. A group-card
// entry is not an app launch, even if the sender used OpenSDK to share it.
const PLAINSTRIDE_MOBILE_APP_ID = "";

function canReturnToApp(entry, mobileAppId = PLAINSTRIDE_MOBILE_APP_ID) {
  return Boolean(mobileAppId && entry && entry.scene === 1069 &&
    entry.referrerInfo && entry.referrerInfo.appId === mobileAppId);
}

module.exports = { canReturnToApp };
