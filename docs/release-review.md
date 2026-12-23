# Release Review: Atlas

**Platform**: iOS 26 (SwiftUI)
**Distribution**: App Store (+ TestFlight)
**Review Date**: 2026-07-18
**Method**: Static audit against the six `release-review` checklists (security,
privacy, UX polish, distribution, API design). Verified against the codebase,
not assumed. Two small findings were fixed in the same session (noted inline).

## Summary

| Priority | Count | Open |
|----------|-------|------|
| 🔴 Critical | 1 | 1 (owned by T22) |
| 🟠 High | 2 | 2 |
| 🟡 Medium | 4 | 2 (2 fixed) |
| 🟢 Low | 2 | 2 |

No security-critical code defects (no hardcoded secrets, no HTTP, no SSL bypass,
RLS on every table). The only true blocker is the missing Privacy Policy URL,
which task **T22** produces next.

---

## 🔴 Critical Issues (Must Fix)

### Privacy: No Privacy Policy / Terms URL

**Where**: App Store Connect metadata + in-app Settings. No privacy-policy or
terms URL exists anywhere in the project (`grep` for privacy/terms links returns
nothing).
**Impact**: A privacy-policy URL is **mandatory** for App Store submission, and
health apps are scrutinized hardest here. Submission is blocked without it.
**Status**: **Owned by T22** (next task) — it generates the policy + terms into
AtlasCoach and records the URLs in `APP_STORE_METADATA.md`. Once live, add an
in-app link (see High #2). Not a code defect; no fix applied here.

---

## 🟠 High Priority (Should Fix)

### API: `coachAPIURL` defaulted to localhost — friend push triggers dead in production  ✅ FIXED

**File**: `Atlas/Utils/Config.swift:20`; callers `Atlas/Services/SocialService.swift:409,528`
**Impact**: `COACH_API_URL` is not defined in `Secrets.xcconfig` or the project,
so `Config.coachAPIURL` always used the `http://localhost:3000` fallback. The
friend-request and share push-trigger calls (`/api/notify-friend-request`,
`/api/notify-share`) therefore hit localhost and silently fail on every real
device.
**Fix applied**: fallback changed to `https://bhagyeshsagole.com` (the deployed
AtlasCoach host), so release builds reach the endpoints even when the build var
is unset. Setting `COACH_API_URL` explicitly per-build is still recommended.

### Distribution: Release bundle id is `com.bhagyesh.Atlas.dev`; APNs topic mismatch

**File**: `Atlas.xcodeproj/project.pbxproj` (`PRODUCT_BUNDLE_IDENTIFIER = com.bhagyesh.Atlas.dev` for **both** Debug and Release); server `AtlasCoach/lib/apns.ts` default prod topic = `com.bhagyesh.Atlas`.
**Impact**: (1) A shipping app whose bundle id ends in `.dev` reads as a
development build. (2) More importantly, APNs delivery requires `apns-topic` ==
the app's bundle id. The server's production topic (`com.bhagyesh.Atlas`) does
not match the installed app (`com.bhagyesh.Atlas.dev`), so **production remote
pushes will not deliver** until they agree.
**Fix**: Decide the final production bundle id and make the entitlement/AASA
appIDs, the App Store Connect record, and the APNs topic all match it. The T19
AASA already lists both `com.bhagyesh.Atlas.dev` and `com.bhagyesh.Atlas` to
cover either choice; pick one and align `lib/apns.ts` (`APNS_BUNDLE_ID`).

### Privacy: Add an in-app Privacy Policy link (after T22)

**Where**: `ProfileSettingsView` (ABOUT section).
**Impact**: The privacy checklist expects the policy reachable in-app; for a
health app this is trust-critical. Currently absent.
**Fix**: Once T22 publishes the URL, add a Settings link. Deferred to T22 so the
link points at a real page.

---

## 🟡 Medium Priority (Fix Soon)

### Distribution: `ITSAppUsesNonExemptEncryption` unset  ✅ FIXED

**File**: `Atlas.xcodeproj/project.pbxproj`.
**Impact**: Without this key, App Store Connect asks the export-compliance
question on every upload, slowing TestFlight/submission.
**Fix applied**: added `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO` to both
Atlas app configs (the app uses only exempt HTTPS/standard crypto).

### API: Claude proxy has no 429 / Retry-After handling

**File**: `Atlas/Services/ClaudeProxyClient.swift:141`
**Impact**: A rate-limited (`429`) response falls through the `200..<300` guard
and surfaces as a generic `httpError`, so the user sees a generic failure with
no "try again shortly" guidance and no backoff. Auth (401) refresh-retry is
handled well; rate limiting is not.
**Fix**: Map `429` to a typed `.rateLimited` case with a friendly message; honor
`Retry-After` where the edge function sets it. Low urgency (server-side limits
are lenient), but recommended before scale.

### API: No offline / reachability detection

**Evidence**: no `NWPathMonitor`/network monitor anywhere.
**Impact**: With no connection, Supabase/Claude calls fail and surface as
generic errors rather than an explicit "you're offline" state. Acceptable for
v1 (the app degrades to cached/last-loaded data in most views) but worth an
offline banner later.

### UX: Verify empty/error states per tab on device

**Evidence**: only one `ContentUnavailableView`; empty/loading/error states are
implemented as custom Theme cards (added in T4/T7), not the system component.
**Impact**: Coverage looks good in code (Home, Nutrition, History, Stats each
have loading/empty/error paths from T7's preview matrix), but the audit is
static — confirm each tab's empty and error states visually on device before
submission.

---

## 🟢 Low Priority / Suggestions

### Distribution: Version 1.0 / build 1

`MARKETING_VERSION = 1.0`, `CURRENT_PROJECT_VERSION = 1`. Correct for a first
release; remember to increment the build number on each TestFlight upload
(T24/CI can automate this).

### Config: Set `COACH_API_URL` explicitly per build

The fallback is now correct, but defining `COACH_API_URL` in the build config
(alongside `SUPABASE_URL`) makes the environment explicit and lets staging vs.
production diverge cleanly.

---

## ✅ Strengths

- **Secrets/keys**: no hardcoded secrets, no Claude/service-role keys in the app;
  only the public Supabase anon key. Auth session stored via `SecureSessionStorage`
  (Keychain).
- **Transport**: HTTPS everywhere, no `NSAllowsArbitraryLoads`, no SSL-validation
  bypass. Claude proxy does session-refresh + one-shot 401 retry with typed errors.
- **Backend security**: RLS enabled + policies on all 17 migration files;
  biometric-gated account deletion; GDPR data export (T16) and account deletion.
- **Privacy**: privacy manifest audited (T1); structured, privacy-annotated OSLog
  with **zero** stray `print()` in app code (T2); error monitoring is a
  network-silent NoOp in DEBUG, sanitized Supabase inserts in Release (T3);
  `NSPrivacyTracking = false`, no ATT/IDFA.
- **Permissions**: user-friendly usage descriptions for camera, mic, speech,
  HealthKit read/write, Face ID; contextual permission priming for camera/mic/
  speech (T13); PhotosPicker avoids full-library access.
- **UX/A11y**: Dynamic Type via scaled `Theme.Font` + VoiceOver labels on core
  flows (T4); multi-state previews (T7); dark-mode-native design; modern
  `UILaunchScreen`; app icon with dark + tinted variants.
- **Engineering**: Swift Testing suites (T5/T6); Swift 6 strict-concurrency audit
  (T9); SwiftUI performance pass (T10); CI build+test (T11); debug menu fully
  `#if DEBUG`-gated (T8).

---

## Recommended Action Plan

1. **[Critical]** Ship the Privacy Policy + Terms and record the URLs — **T22** (next).
2. **[High]** Decide the final production bundle id; align entitlement/AASA/App
   Store Connect and the APNs `APNS_BUNDLE_ID` topic so production pushes deliver.
3. **[High]** After T22, add the in-app Privacy Policy link in Settings.
4. **[High]** ✅ `coachAPIURL` production fallback — fixed.
5. **[Medium]** ✅ `ITSAppUsesNonExemptEncryption = NO` — fixed.
6. **[Medium]** Add `429`/`Retry-After` handling to `ClaudeProxyClient`.
7. **[Medium]** Verify each tab's empty/error states on device.
8. **[Low]** Set `COACH_API_URL` per build; bump build number per TestFlight upload.

**Zero unaddressed Criticals in code.** The one Critical (privacy policy) is a
content deliverable handled by T22; both small technical fixes were applied and
the build passes.
