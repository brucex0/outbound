# Invitations And Earned Entitlements

Open this when changing Plainstride Plus capability gates, referral rewards, contribution codes, or reward qualification.

## Paid Capability Contract

Plainstride Plus is one user-facing bundle backed by separate server capabilities:

- `ai_planning_dynamic`: Gemini-backed plan evaluation; users without access retain deterministic, safety-bounded plan adjustments.
- `live_coach_dynamic`: generated live-coaching plans and speech; users without access retain the reviewed fixed audio pack.
- `live_cheer_voice`: original voice cheers during live sharing; basic live location sharing remains free.

The backend is authoritative. A live-sharing session snapshots voice-cheer access at creation so expiration cannot interrupt an active run.

The persisted `paywall_enabled` feature control defaults to disabled when no row exists. While disabled, every user is allowed all three Plus capabilities and clients hide purchase entry points. Enabling it restores entitlement-based access checks.

## Rewards Center Visibility

- `FeatureControl.key = rewards_center_enabled` defaults to false when absent and is returned as `featureControls.rewardsCenterEnabled` alongside `paywallEnabled` in `GET /v1/rewards` and the admin feature-controls response.
- This controls only updated clients’ Rewards Center entry, reward summary, and code-redemption destinations. It does not change Plus access, existing grants, referral claims/qualification, My invite/QR connections, or invitation reward wording. Backend mutation APIs remain available.
- Both clients start hidden, refresh on signed-in launch/account change, foreground, and surface entry, and reuse a successful snapshot for at most 60 seconds between these triggers. There is no polling. An enabled same-account screen stays mounted during refresh; disabled responses or stale refresh failure hide it and close its destinations. Initial loads, account switches, and missing response fields fail closed. Obsolete account responses are discarded.
- The flag is not a remote kill switch for older installed clients: they require an app update before honoring it. Backend deployment and client release remain separate rollout steps.

## Personal Invitation Rewards

- Each `ReferralLink` is a permanent eight-character personal code using lowercase letters and digits. The backend enforces uniqueness and retries collisions. Loading the personal surface once replaces an older-format pre-release code; the resulting eight-character code does not rotate.
- The personal QR and shared invitation use the same canonical `/invite/r/:code` URL. Opening it previews the inviter's Social profile with an explicit Connect action; an eligible new member also claims the referral. The older `/connect/:code` route remains a compatible connection-link parser for eight-character codes.
- Referral share copy tells recipients who install the app to return to the original message and tap the link again. The web invitation landing page repeats these steps because App Store installation does not preserve the referral URL.
- A new account can claim one inviter during its first seven days. The window is measured from the invitee's account creation; the inviter's permanent code does not expire after seven days.
- The invitee immediately receives 30 days of Plus.
- A non-founding inviter receives 30 days after the invitee saves an activity lasting at least 10 minutes.
- Founding members keep the same permanent invitation code and activation counts, but receive no inviter reward. Their client copy describes only the new runner's benefit.
- Claims and grants are idempotent. Self-referrals and inviter changes are rejected.
- `GET /v1/rewards` returns the member-specific, server-authoritative referral terms. Clients localize prose around those structured values instead of embedding reward amounts or qualification thresholds.

## Client Surfaces

- Me shows Plainstride Plus only when paywall enforcement is enabled, Rewards Center only when its visibility flag is enabled, and My invite independently on iOS and Android. Empty benefits containers are omitted.
- Rewards Center shows active earned or granted Plus capabilities. RevenueCat-only access remains on the separate Plus subscription screen.
- Rewards Center links to a dedicated code-redemption screen instead of embedding redemption fields in the reward summary.
- My invite owns the QR, permanent personal code, copy and share actions, reward explanation, and qualified and pending invitation counts.
- The owner-only QR button on the Me profile card opens this same My invite screen with QR-specific entry analytics, preserving fast in-person connection without maintaining a separate product surface.

## Contribution Codes

Entitlement codes are high-entropy, stored only as SHA-256 digests, and grant a bounded Plus duration. Codes have a label, expiration, redemption limit, and revocation status. Issue one from `backend/` with:

```bash
npm run rewards:issue-code -- <label> [durationDays] [maxRedemptions]
```

The command prints the redeemable code once. Do not place codes in logs, analytics, or support transcripts.

## Grant Composition

`FeatureEntitlement` stores current effective access. `EntitlementGrantLedger` records immutable referral, contribution, and manual admin grants. Earned durations extend the active `earned_plus` expiration instead of replacing subscription, founding, promotional, or independently revocable admin grants.

When a RevenueCat subscription is active, newly earned Plus time begins after the paid expiration date. A later subscription reconciliation moves still-unused earned time after the updated paid expiration so the two grants do not overlap. `GET /v1/rewards` exposes the saved whole-day balance as `bankedRewardDays`.

RevenueCat store purchases use the independent `revenuecat` source. Its `plainstride_pro` entitlement grants the same capability bundle, but never replaces or shortens earned, founding, contribution, or admin access. See `docs/subscriptions.md` for purchase and reconciliation setup.

## API

- `GET /v1/rewards`: personal code, member-specific referral program, referral counts, saved reward days, claim state, and effective capability access.
- `POST /v1/rewards/referrals/claim`: claim a personal invitation code.
- `POST /v1/rewards/codes/redeem`: redeem a contribution entitlement code.
- Existing `POST /v1/social/referrals/:code/claim` uses the same reward service for universal-link compatibility.

## Rewards Administration API

All routes below require a valid Plainstride bearer token whose account email appears in the comma-separated `REWARDS_ADMIN_EMAILS` environment variable. An empty allowlist denies every admin request. Use verified first-party sign-in for the portal; never embed a shared admin token in browser code.

- `GET /v1/admin/rewards/me`: verify the current administrator.
- `GET /v1/admin/rewards/summary`: dashboard counts.
- `GET /v1/admin/rewards/feature-controls`: read the current paywall and Rewards Center controls.
- `PUT /v1/admin/rewards/feature-controls/paywall`: enable or disable entitlement enforcement with `{ "enabled": boolean, "reason": string }`.
- `PUT /v1/admin/rewards/feature-controls/rewards-center`: show or hide Rewards Center with `{ "enabled": boolean, "reason": string }`; the change is atomic with its audit record.
- `GET /v1/admin/rewards/codes`: list and filter contribution codes without exposing code material.
- `POST /v1/admin/rewards/codes`: issue a code with label, duration, redemption limit, expiration, and required reason. The plaintext code is returned once.
- `PATCH /v1/admin/rewards/codes/:id`: update a code label, expiration, or redemption limit without exposing its digest.
- `POST /v1/admin/rewards/codes/:id/revoke`: prevent future redemption.
- `POST /v1/admin/rewards/codes/:id/activate`: reactivate a non-expired code.
- `GET /v1/admin/rewards/redemptions`: inspect code usage.
- `GET /v1/admin/rewards/referrals`: inspect pending and qualified referrals.
- `GET /v1/admin/rewards/users` and `GET /v1/admin/rewards/users/:id`: find a user and inspect reward state.
- `POST /v1/admin/rewards/users/:id/grants`: grant bounded or permanent Plus access.
- `POST /v1/admin/rewards/users/:userId/entitlements/:entitlementId/revoke`: revoke one effective grant.
- `GET /v1/admin/rewards/audit`: inspect the immutable operator audit trail.

List endpoints accept bounded `limit` and `offset` pagination. Mutation bodies require a human-readable `reason`. Issuance, status changes, grants, and revocations are committed atomically with an `AdminRewardAuditEvent`. Audit metadata excludes plaintext reward codes.

Revoking an entitlement code blocks future use but deliberately leaves prior grants intact. Revoke an already-issued user entitlement separately when required.

Routine operations start in the same-origin web portal at `/admin`, with rewards at `/admin/rewards`. See `docs/rewards-admin-portal.md` for OAuth setup, deployment configuration, security boundaries, and operator workflows.

Example issuance body:

```json
{
  "label": "September contributor",
  "durationDays": 90,
  "maxRedemptions": 1,
  "expiresAt": "2026-10-01T00:00:00.000Z",
  "reason": "Reward approved documentation contribution"
}
```

## Analytics And Privacy

The client records only reward-surface exposure, bounded code type, success/failure, share or copy source, founding-versus-reward-eligible invitation policy, and bounded Me destination. Codes, user IDs, campaign labels, grant references, and expiration timestamps are excluded.

## Database Rebuild

This project uses Prisma schema push rather than checked-in migrations. Rebuild local data after adopting this schema:

```bash
cd backend
npm run db:rebuild
```
