# App Themes

## Appearance Mode

- Settings → Appearance offers System, Light, and Dark modes.
- The selection is persisted in `UserDefaults` by `AppearancePreferences` and applied at the app root with SwiftUI's `preferredColorScheme`.
- System is the default for people who have not chosen a mode on iOS or Android. Saved System, Light, and Dark selections remain respected. Theme colors remain a separate preference and adapt within the selected appearance.
- iOS stable UIKit presentations seed their native hosting-controller appearance from the resolved app environment before presenting, then keep it synchronized while open. This includes the full-screen route planner; do not wait for SwiftUI's preferred appearance to update the first transition or replace the retained content to refresh appearance.

Open this when adding, changing, or applying an app theme or editing appearance settings.

## Product Rules

- Theme is an app appearance preference, not a companion identity or avatar.
- The permanent entry point is `Settings > Appearance > Theme`. It opens the shared appearance chooser with mode controls and rich theme previews; do not maintain a second picker presentation.
- In Settings, keep the System/Light/Dark control visible in the Appearance section and open the chooser from a Theme row showing the current theme. The chooser presents the mode control and a single-column list of gradient theme previews with a selected marker; Android uses its standard back navigation to close the screen.
- Assistant requests such as “change app theme” open that shared appearance chooser directly.
- Today has no appearance shortcut or discovery tip; keep its toolbar focused on activity preparation.
- Keep the list intentionally finite. The current eight themes cover restrained, natural, warm, celebratory, and high-energy personalities without categories or pagination.
- Theme changes apply immediately and persist in `UserDefaults` through `GuideCatalogStore`.

## Current Themes

| Theme | Personality | Palette direction |
| --- | --- | --- |
| Victory Gold | Optimistic, celebratory default | Pale gold, amber, bronze action |
| Indigo | Confident and polished | Deep indigo, violet, teal action |
| Ocean | Cool and clear | Cobalt, cyan, blue action |
| Forest | Grounded and outdoorsy | Evergreen, leaf green, green action |
| Rose | Warm and expressive | Berry, coral rose, deep rose action |
| Aurora | Luminous and imaginative | Violet, turquoise, pink |
| Electric Lime | Sporty and fresh | Lime, emerald, deep green action |
| Neon Pulse | Bold nighttime energy | Hot magenta, electric violet |

Victory Gold is the first-launch default and appears first in the picker. The remaining themes progress from familiar and calm to the most visually energetic choices.

The retired `sunset` and `solarFlare` persisted values decode as Victory Gold.

## Theme Contract

`OutboundTheme` owns the complete visual system for each theme:

- `accentColor`: navigation tint, compact accents, selection marks, and primary swatches.
- Accent and action colors retain one dynamic provider per theme. Repeated reads must compare equal so unrelated store refreshes do not supply a new native navigation/button tint. Providers still resolve light/dark traits dynamically, and selecting another theme immediately selects its own cached color. UIKit layer colors must explicitly re-resolve on appearance changes.
- `secondaryColor`: complementary color used to make each theme more than a monochrome tint.
- `actionColor`: readable filled-button color; it may be deeper than the accent.
- `actionForegroundColor`: black or white chosen from the resolved action fill’s relative luminance for compact primary text. It adapts to each appearance independently and must be used for all action-filled controls, including default primary buttons.
- `heroGradient`: three-stop gradient for prominent themed surfaces.
- `heroLeadingColor`: opaque leading hero stop for solid surfaces paired with hero foreground.
- `glowColor`: restrained theme-colored shadow for hero surfaces and preview swatches.
- `heroForegroundColor`: readable content color over the actual hero gradient. Bright themes use dark foregrounds; darker themes use white.
- Dark appearance values: every palette property uses adaptive light and dark colors rather than opacity alone.
- Android defines the complete neutral Material surface-container ramp for both appearances, and the app-root surface supplies the matching foreground color to direct Compose screens.
- Android maps Material `primary` to the selected theme accent, matching the iOS root `.tint`; use the action color only for components whose design calls for a filled action. Primary foregrounds must retain readable contrast in every palette.
- Android interactive maps and Social route previews explicitly follow the resolved app appearance, including in-app Light/Dark overrides and live changes. Shared route-map construction also seeds that appearance and an opaque theme background before its first frame; live updates retain the existing map/camera. Social bitmap caches separate light and dark snapshots; exported share cards retain their existing independent appearance. Map camera state and semantic route/pin colors remain independent of appearance selection. Google Maps native dark tiles do not support JSON styling, so dark maps use the native style with POI labels; the existing POI suppression remains in light saved-activity/Social maps.
- Android status and navigation bar icon contrast follows the app's selected appearance mode, including when it differs from the device setting.

The selected theme is also injected through `EnvironmentValues.outboundTheme`. Any view whose rendering depends on a theme must read that environment value so SwiftUI refreshes it immediately. Do not read `UserDefaults` directly from a view.

## Applying Themes

- Shared companion-style cards use `OutboundCard(style: .companion)`.
- Shared filled actions use `OutboundPrimaryButton`; native product buttons use `OutboundButtonStyle` for explicit neutral or action surface/foreground pairs. See the contrast rules and audit coverage in [design-system.md](design-system.md).
- Companion explanations use `AIExplanationView`.
- Feature-specific themed elements should read `@Environment(\.outboundTheme)` and select the appropriate contract color.
- iOS Today map route summaries follow the selected `heroGradient`, with `mapRouteForegroundColor` and a route-only `mapRouteContrastScrim` for at least 4.5:1 compact-text contrast across all stops. Shared hero cards retain their original gradients. Victory Gold stays exact: no scrim and black route ink.
- Today goal summaries use the quieter opaque `mapGoalColor` and paired `mapGoalForegroundColor`, preserving Gold’s adaptive pale leading stop and dark ink. Both Today pills react immediately to theme changes; standalone route/goal surfaces retain their existing styling.
- Today weather text/symbol, Notification Center bell and vertical action-rail glyphs use `accentColor` over neutral surfaces/scrim. Their unread badge remains semantic red/white; photo thumbnails keep their original colors.
- Semantic colors remain semantic. Do not theme destructive actions, warnings, map meaning, health states, or accessibility status colors.

## Adding A Theme

1. Add one `OutboundTheme` case and display name.
2. Define adaptive accent, secondary, action, and all three hero-gradient stops.
3. Verify hero foreground contrast in light and dark appearance.
4. Add an intentional glow color through the shared contract; do not add feature-local shadows.
5. Check the current-theme preview in Settings and the shared chooser's gradient preview.
6. Confirm Today, shared hero cards, buttons, tab tint, and companion explanations update without leaving the screen.
7. Keep the total list small enough to scan. Adding a theme should fill a distinct personality or color-space gap, not duplicate an existing option.

- Victory Gold hero gradients use the secondary gold as the middle stop on both platforms, in light and dark appearance; using the darker accent here makes Android hero cards and floating controls visibly brown compared with iOS.
