// App invitation links must use the host in the iOS associated-domain entitlement.
// PUBLIC_WEB_BASE_URL also configures unrelated web links and is not this contract.
const appInvitationOrigin = "https://plainstride.ai";
// Keep forwarded links and app browser handoffs in the same browser cookie scope.
export const runBoardOrigin = "https://run.plainstride.ai";

export function activityEventInviteURL(token: string): string {
  return `${appInvitationOrigin}/invite/activity/${encodeURIComponent(token)}`;
}
