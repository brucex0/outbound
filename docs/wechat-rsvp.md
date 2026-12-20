# WeChat running-group RSVP prototype

This local experiment models the RSVP and arrival experience for Chinese-speaking running groups in the US and Canada. The Seattle runs, roster, clock, and chat are fixtures. The RSVP demo uses no credentials, network requests, or analytics.

## Run the demo

- **Browser** — Open [preview/index.html](../prototypes/wechat-rsvp/preview/index.html) directly. Enter a fictional nickname on the first signup. After **发送**, the next occurrence prefills your editable nickname, distance, pace and unit from the latest sent signup. Use **演示场次** to switch between December 26 and January 2. Reopening the same occurrence restores your committed signup, its companions and arrival status. Each occurrence requires an explicit **发送**. Pressing Enter inside a text field leaves the draft unsubmitted.
- **Browser data** — The demo uses `localStorage` for the current browser and keeps a separate record for each occurrence. Drafts stay in memory. Withdrawal removes the active signup, its companions and arrival status. The self fields remain available for the next signup until cleared. Use **清除本地演示数据** on a shared browser to remove both demo records and the remembered fields. Other tabs sharing that storage also discard the cleared signup, arrival and any draft based on the cleared record. If storage is unavailable, the footer explains that changes stay on the current page. If clearing fails, retry with the same button or clear the site's data in browser settings. Storage for direct `file:` URLs depends on the browser. To test on a local HTTP origin instead, serve `prototypes/wechat-rsvp/` locally and open `/preview/`.
- **WeChat DevTools** — Import `prototypes/wechat-rsvp/` as a Mini Program, with the included `touristappid` configuration or DevTools' no-AppID mode. Compile the default entry with base library 3.7.8 or later. The native prototype uses the shared RSVP model with a prefilled fictional nickname and an in-memory signup that resets on restart.
- **Flow** — Review the roster and optionally add a distance, pace or companion. The unit selector applies to distance and pace for that row. **发送** updates the roster once and opens a simulated chat message. Tap the message to edit or withdraw the RSVP. **取消** discards the current draft. **我到了** checks in the signed-up runner and **撤销到场** undoes it. A companion increases the RSVP count only. Edits preserve self check-in, withdrawal clears it, and arrival never generates a chat message.
- **Clock** — The mock clock is fixed at 07:50 Pacific on each selected date for an 08:00 start. Check-in follows the [Plainstride arrival window](social.md#explicit-arrival-check-in-ios-iteration-1), from 30 minutes before the start through the instant before the end, for an eligible in-person signup.

### Standalone browser preview

Build one HTML file for offline sharing or serving as a single response. The build inlines and minifies the local CSS and scripts, and the direct preview above needs no build step. Run from the repository root.

```sh
npm exec --yes --package=esbuild@0.28.2 -- node prototypes/wechat-rsvp/build-preview.js > /tmp/plainstride-wechat-rsvp.html
```

If esbuild 0.28.2 is already on `PATH`, run the `node` command directly to build offline. Open the generated HTML directly or serve it locally. Browser storage stays scoped to the preview's origin.

Run focused model checks from the repository root:

```sh
node --test prototypes/wechat-rsvp/rsvp.test.js
```

## Optional app links

- The browser preview offers the [Plainstride download page](https://plainstride.ai/#download), App Store and Google Play. These are real links that receive no signup data. No installation is required to RSVP or check in.
- In a group chat, the Mini Program opens the HTTPS landing page using a [web-view](https://developers.weixin.qq.com/miniprogram/dev/component/web-view.html). An eligible organization must configure and verify `plainstride.ai` as a business domain. The page may be unavailable in guest mode and store navigation depends on the client. The prototype also shows store search instructions.
- For a [direct launch from the app](https://developers.weixin.qq.com/miniprogram/dev/framework/open-ability/launchApp.html), set `PLAINSTRIDE_MOBILE_APP_ID` in `miniprogram/appLink.js` to the public mobile app ID after approval. Only a matching app launch in scene 1069 enables the native return button. A card opened from a group goes to the landing page. No real AppID is configured.

## WeChat capability probe

A separate compile condition, **聊天工具入口测试** (`pages/rsvp/index?probe=1`), exposes a button that attempts `wx.openChatTool` for the independent Skyline subpackage. An eligible host displays the WeChat chat picker. Test only with a designated test chat and an eligible AppID. The packaged page reports whether the API category is `chatTool` without accessing the chat or its members. Cancelled and blocked opens keep the local RSVP flow available.

The packaged [Chat Tools beta guide](https://developers.weixin.qq.com/miniprogram/en/dev/framework/open-ability/chatTool.html) lists base library 3.7.8 and WeChat 8.0.56 or later on iOS and Android. The overseas [Reservation/Registration category](https://developers.weixin.qq.com/miniprogram/en/product/material/#Tools-2) describes RSVP-style services. Eligibility for [Chat Tools Open Mode](https://developers.weixin.qq.com/miniprogram/en/dev/framework/open-ability/chatToolOpenMode.html) is a separate approval question. This experiment establishes neither AppID eligibility nor what an observer sees in a real chat. [WeChat's form docs](https://developers.weixin.qq.com/miniprogram/dev/component/form.md) also say the send callback does not confirm delivery.

## Possible Plainstride integration

For a US or Canadian business, [Tencent's overseas Mini Program FAQ](https://kf.qq.com/faq/190712yYfY7v190712u2YjQ3.html) lists US$99 per verification application, including unsuccessful applications, and 7–15 working days after payment and complete documentation. [Tencent's verification guide](https://developers.weixin.qq.com/miniprogram/product/renzheng.html) describes annual review to retain verified status. Confirm renewal and any separate mobile app fees in the relevant account. A regular invitation link shared through the phone's share sheet requires no Tencent registration.

- A captain creates a run in Plainstride. A regular HTTPS invitation can go through the operating system share sheet without integrating the WeChat SDK. A native Mini Program card requires [Tencent mobile app approval](https://developers.weixin.qq.com/doc/oplatform/Mobile_App/Share_and_Favorites/Share_and_Favorites.html), a Mini Program and OpenSDK on [iOS](https://developers.weixin.qq.com/doc/oplatform/Mobile_App/Share_and_Favorites/iOS.html) and [Android](https://developers.weixin.qq.com/doc/oplatform/Mobile_App/Share_and_Favorites/Android.html). Bind both products to the same Open Platform account. Provide an event-specific Mini Program path and a safe web fallback. The captain selects the group and confirms in WeChat. No chat ID, roster or location needs to be embedded in the invitation.
- Reuse existing [guest invitation policy](run-groups.md#unified-activity-invitations-and-weekly-guest-rsvps). Use an opaque, signed invitation bound to the exact event and start time, with server-side eligibility checks. Verify the code from `wx.login` on the server and scope the resulting OpenID to the AppID. Treat this as a verified guest identity. Link to a Plainstride account only with explicit consent and verification. Display nicknames are unlinked labels.
- Authorize signup reads, edits, withdrawals and arrival changes on the server against one RSVP per verified identity and occurrence. Browser data and display nicknames confer no access to an RSVP. Return the current signup and arrival counts to the captain and authorized guests. Sharing a snapshot to chat should be voluntary. A cancelled or failed share must not roll back the RSVP. Test Chat Tools separately before relying on direct group posts or dynamic subtitles. A normal OpenSDK card does not establish that the group is bound to Chat Tools.
- Preserve captain-only visibility by default for email-based guest rosters and keep emails private. Any group-visible roster would require an explicit opt-in. Signup and check-in should use server state, independent of chat text and delivery. Guest arrival is absent from the current API. This prototype makes no API changes.
