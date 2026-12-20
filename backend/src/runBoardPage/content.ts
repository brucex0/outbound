import type { RunBoardRunner } from "../runBoardPage.js";

const en = {
  beta: "Beta",
  language: "Language",
  going: "Going",
  arrived: "Arrived",
  finished: "Finished",
  webCounts: "All participants",
  refresh: "Refresh",
  refreshed: "Run board updated.",
  signup: "Sign up",
  edit: "Edit",
  saveEdit: "Save changes",
  withdraw: "Withdraw RSVP",
  confirmWithdraw: "Withdraw your RSVP? This also removes anyone you added.",
  submitSection: "Sign up for this run",
  mine: "Your signup",
  signedUp: "Signed up",
  checkedIn: "Checked in",
  done: "You finished",
  arrive: "I'm here",
  finish: "I'm done",
  arrivalWindow: "Check-in opens 30 minutes before the run.",
  arrivalClosed: "Check-in is closed.",
  companionNote: "Ask before adding someone.",
  privacyTitle: "Privacy & saved details",
  meetup: "Meetup",
  roster: "Web roster",
  showAll: "Show all",
  showLess: "Show less",
  you: "You",
  noRunners: "No web signups yet.",
  self: "You",
  companion: "Companion",
  nickname: "Nickname",
  distance: "Distance",
  unit: "Unit",
  pace: "Pace",
  optionalFields: "Distance & pace",
  addCompanion: "+ Companion",
  remove: "Remove",
  cancel: "Cancel",
  privacy: "Runners who sign up here can see your nickname, pace, distance and attendance. Organizers see guest names and attendance.",
  consent: "Signing up shares your details with runners and organizers.",
  editConsent: "Runners and organizers will see your changes.",
  remember: "This browser saves your details. Return here to manage your signup.",
  clear: "Clear details",
  cleared: "Saved details cleared from this browser.",
  storageOff: "This browser couldn’t remember your details.",
  clearFailed: "Couldn’t clear saved details. Try again or clear this site’s data in your browser.",
  badName: "Enter a nickname of 1–24 characters.",
  badDistance: "Enter a positive distance of up to 7 characters, or leave it blank.",
  badPace: "Enter a pace like 9:30 (minutes:seconds), or leave it blank.",
  saved: "Signup saved.",
  withdrawn: "Signup withdrawn.",
  arrivalSaved: "You’re checked in.",
  finishSaved: "Run finished.",
  conflict: "The run or your signup changed. Review the latest details and try again.",
  newRun: "This link now shows a different run date. Review it before signing up.",
  forbidden: "Allow this site’s cookies, then refresh. They let this browser manage your signup.",
  unavailable: "This run board is unavailable.",
  invalid: "Check your signup details and try again.",
  throttled: "Too many requests. Wait a moment and try again.",
  refreshFailed: "Couldn’t refresh the run board. Try again when you’re connected.",
  mutationUnknown: "Couldn’t confirm the update. The board has been refreshed. Check your status before trying again.",
  recoveryNeeded: "Couldn’t confirm the update. Refresh the board before trying again.",
  openApp: "Open Plainstride",
  claim: "Link account",
  claimHint: "Don’t share this link. Accept in the app within 10 minutes to manage your signup there. Group membership required for group runs. Companions stay here.",
  reviewLink: "Review in Plainstride",
  linkFailed: "Couldn’t prepare your link. Refresh and try again.",
  linked: "Your signup is linked",
  managed: "Manage your signup in Plainstride.",
  withdrawCompanions: "Withdraw companions",
  confirmCompanions: "Remove all your companions from this run? Your own signup will stay.",
  removedCompanions: "Companions withdrawn.",
  email: "Use email instead",
  share: "Share",
  copy: "Copy link",
  copied: "Run link copied.",
  shareFailed: "Couldn’t open sharing. You can copy the link below.",
  manualCopy: "Select and copy this run link.",
};

const zh: typeof en = {
  beta: "测试版",
  language: "语言",
  going: "已报名",
  arrived: "已到场",
  finished: "已完成",
  webCounts: "全部参加者",
  refresh: "刷新",
  refreshed: "报名名单已更新。",
  signup: "发送",
  edit: "编辑",
  saveEdit: "保存修改",
  withdraw: "取消报名",
  confirmWithdraw: "取消报名，并将你和同行跑友从本次名单中移除？",
  submitSection: "报名参加本次跑步",
  mine: "我的报名",
  signedUp: "已报名",
  checkedIn: "已到场",
  done: "已完成",
  arrive: "我到了",
  finish: "我完成了",
  arrivalWindow: "活动开始前 30 分钟可签到。",
  arrivalClosed: "签到已关闭。",
  companionNote: "请先征得同行人同意。",
  privacyTitle: "隐私与信息保存",
  meetup: "集合地点",
  roster: "网页报名名单",
  showAll: "展开全部",
  showLess: "收起",
  you: "你",
  noRunners: "还没有网页报名。",
  self: "本人",
  companion: "同行跑友",
  nickname: "昵称",
  distance: "距离",
  unit: "单位",
  pace: "配速",
  optionalFields: "距离和配速",
  addCompanion: "＋ 添加同行人",
  remove: "移除",
  cancel: "取消",
  privacy: "网页报名者可见昵称、配速、距离和出席状态。组织者可见昵称和出席状态。",
  consent: "报名后，跑友和组织者可见你的报名信息。",
  editConsent: "跑友和组织者可见你的修改。",
  remember: "此浏览器会记住你的信息。请在这里管理报名。",
  clear: "清除信息",
  cleared: "已清除此浏览器中保存的信息。",
  storageOff: "此浏览器无法记住你的信息。",
  clearFailed: "无法清除已保存的信息。请重试，或在浏览器中清除此网站的数据。",
  badName: "请输入 1–24 个字符的昵称。",
  badDistance: "请输入不超过 7 个字符的正数距离，也可留空。",
  badPace: "请输入如 9:30 的配速（分:秒），也可留空。",
  saved: "报名已保存。",
  withdrawn: "报名已取消。",
  arrivalSaved: "已签到。",
  finishSaved: "已完成。",
  conflict: "活动或你的报名有变动。请查看最新信息后重试。",
  newRun: "此链接现在显示另一场跑步。请确认日期后再报名。",
  forbidden: "请允许此网站使用 Cookie，然后刷新。浏览器需要它来管理你的报名。",
  unavailable: "此报名页面已无法使用。",
  invalid: "请检查报名信息后重试。",
  throttled: "操作过于频繁。请稍等片刻再试。",
  refreshFailed: "暂时无法刷新。请在网络恢复后重试。",
  mutationUnknown: "未能确认操作结果。页面已刷新，请查看当前状态后再试。",
  recoveryNeeded: "未能确认操作结果。请先刷新页面再试。",
  openApp: "打开 Plainstride",
  claim: "关联账号",
  claimHint: "个人链接 10 分钟内有效，请勿转发。在应用中确认后可管理本人报名。跑团活动仅限成员关联。同行人仍在此管理。",
  reviewLink: "在 Plainstride 中确认",
  linkFailed: "暂时无法生成个人链接，请刷新后重试。",
  linked: "报名已关联到账号",
  managed: "请在 Plainstride 中管理本人的报名。",
  withdrawCompanions: "取消同行跑友的报名",
  confirmCompanions: "确定取消所有同行跑友的报名吗？你本人的报名会保留。",
  removedCompanions: "已取消同行跑友的报名。",
  email: "用邮箱报名",
  share: "分享",
  copy: "复制链接",
  copied: "跑步链接已复制。",
  shareFailed: "无法打开分享菜单。你可以复制下方链接。",
  manualCopy: "请选择并复制此跑步链接。",
};

export const runBoardCopy = { en, zh };
export type RunBoardLanguage = keyof typeof runBoardCopy;
export type RunBoardCopyKey = keyof typeof en;

export function runBoardSchedule(
  startsAt: string, endsAt: string, timeZone: string, locale: string,
): { date: string; times: string } {
  const start = new Date(startsAt);
  const end = new Date(endsAt);
  try {
    new Intl.DateTimeFormat(locale, { timeZone });
  } catch {
    timeZone = "UTC";
  }
  const day = new Intl.DateTimeFormat(locale, {
    timeZone, weekday: "long", month: "long", day: "numeric", year: "numeric",
  });
  const clock = new Intl.DateTimeFormat(locale, { timeZone, hour: "numeric", minute: "2-digit" });
  const zone = new Intl.DateTimeFormat(locale, { timeZone, timeZoneName: "short" });
  const zoneAt = (date: Date) => zone.formatToParts(date).find(part => part.type === "timeZoneName")?.value ?? timeZone;
  const startDay = day.format(start);
  const endDay = day.format(end);
  const startZone = zoneAt(start);
  const endZone = zoneAt(end);
  const endDisplay = startDay === endDay ? clock.format(end) : `${endDay}, ${clock.format(end)}`;
  return {
    date: startDay,
    times: startZone === endZone
      ? `${clock.format(start)} – ${endDisplay} ${endZone}`
      : `${clock.format(start)} ${startZone} – ${endDisplay} ${endZone}`,
  };
}

export function runBoardLinks(boardUrl: string, appUrl: string, emailUrl: string | null) {
  try {
    const canonical = "https://plainstride.ai";
    const board = new URL(boardUrl);
    const token = /^\/rsvp\/([A-Za-z0-9_-]+)$/.exec(board.pathname)?.[1];
    if (!token || board.href !== `https://run.plainstride.ai/rsvp/${token}`) return null;
    const emailPath = `/runs/${token}?email=1`;
    return {
      board: board.href,
      path: board.pathname,
      app: appUrl === `${canonical}/invite/activity/${token}` ? appUrl : null,
      email: emailUrl === emailPath ? emailUrl : null,
    };
  } catch {
    return null;
  }
}

export function validateRunBoardRunner(
  entry: RunBoardRunner,
): { runner: RunBoardRunner } | { field: "name" | "distance" | "pace"; message: RunBoardCopyKey } {
  const name = entry.name.trim();
  const distance = entry.distance.trim().replace(",", ".");
  const pace = entry.pace.trim().replace("：", ":");
  if (!name || name.length > 24 || /[\p{Cc}\u2028\u2029]/u.test(name)) {
    return { field: "name", message: "badName" };
  }
  if (distance && (distance.length > 7 || !/^(?:\d+(?:\.\d+)?|\.\d+)$/.test(distance) || Number(distance) <= 0)) {
    return { field: "distance", message: "badDistance" };
  }
  if (pace && (!/^\d{1,2}:[0-5]\d$/.test(pace) || /^0{1,2}:00$/.test(pace))) {
    return { field: "pace", message: "badPace" };
  }
  return { runner: { name, distance, pace: pace ? pace.padStart(5, "0") : "", unit: entry.unit } };
}
