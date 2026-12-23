# Atlas — TestFlight Beta Plan (T24)

A structured beta for a **health/fitness app built by a solo developer**. Health
apps warrant the *extended* schedule: recovery/HealthKit flows behave differently
across devices, OS versions, and real training data, and there's no team to
dogfood, so outside eyes matter more.

Feedback flows into the in-app **Send Feedback** form (T15 → Supabase `feedback`
table) plus TestFlight's built-in feedback — the two channels this plan is built
around.

---

## 1. TestFlight configuration

### Internal group — "Atlas Internal" (no Beta App Review, immediate builds)

- **Testers:** you + 3–8 trusted people (friends who lift/run, a fellow iOS dev).
  Enable **Automatic Distribution** so every upload reaches them.
- **Focus:** crashes and obvious breakage before anyone else sees the app.
- **Duration:** ~2 weeks (Weeks 1–2), fix crash-level bugs daily.

### External groups (require Beta App Review on the first build, ~24–48h)

| Group | Size | Cohort | What to test |
|-------|------|--------|--------------|
| Wave 1 – Athletes | 50–150 | Lifters, runners, hybrid athletes | Log a real week of workouts + meals; connect Apple Health; check readiness/recovery makes sense |
| Wave 1 – Newcomers | included above | Casual / first-time | Onboarding + first 5 minutes: was anything confusing before the first workout logged? |
| Accessibility | 5–10 | VoiceOver / Dynamic Type users | Complete core tasks eyes-free and at AX text sizes (pairs with the T4 audit) |
| Coaches | 5–10 | Domain experts | The coach-connection code + coach messages + shared athlete data flow (needs the AtlasCoach web portal too) |

Stagger invites; give each group its own "What to Test." Use the **public link**
as a pre-launch waitlist on socials (start the cap ~100, raise as feedback holds)
— those testers convert to day-one installers for launch-velocity.

---

## 2. Recruitment

- **Sources:** r/fitness, r/running, r/weightroom, r/iOSBeta; iOS dev Mastodon
  (#iosdev) / iOS Dev Weekly; ProductHunt Upcoming; friends who train.
- **Incentive:** early access + credit in the in-app **About** screen for engaged
  testers + lifetime "founder" status if/when paid tiers arrive. **No cash.**
- **Outreach draft:** "Building Atlas — a calm iOS fitness tracker that puts
  workouts, nutrition, and Apple Health recovery in one place. Looking for
  lifters/runners to try the TestFlight beta and tell me what's confusing.
  [public link]"

---

## 3. Feedback channels

1. **In-app Send Feedback (T15)** — always available in Settings; sends category,
   1–5 sentiment, message, and app/device version to Supabase. Triage by
   category; a 1–2 rating routes to support, 4–5 to the review-prompt path.
2. **TestFlight built-in** — screenshot + note + automatic crash reports. Upload
   dSYMs with every build so crashes symbolicate.
3. **End-of-wave survey (≤5 questions, emailed 5–7 days in):** overall rating
   (1–5); most confusing part (free text); the one feature that'd make you use it
   daily (free text); would you pay, and how much; NPS (0–10).
4. **1-on-1 interviews:** 5–8 per wave — mix heavy users, one-and-done droppers,
   and one accessibility tester. 20–30 min. Understand, don't defend.

**Signal vs. noise:** 1 mention = anecdote, 3 = pattern, 5+ = must-fix, 10+ =
showstopper. Weight a thoughtful power user over ten "looks good"s.

---

## 4. Timeline (extended 10-week, health-app)

| Week | Phase | Key activities |
|------|-------|----------------|
| 1 | Setup | Configure groups + "What to Test"; confirm T15 feedback works; fill App Review demo account |
| 2 | Internal alpha | 3–8 internal testers; fix crashes daily; validate core flows end-to-end |
| 3 | Beta App Review + Wave 1 | Submit first external build; invite Athletes + Newcomers on approval |
| 4 | Wave 1 analysis | Survey + 5–8 interviews; categorize P0–P3; fix P0/P1 |
| 5 | Wave 2 build | New build; widen invites; add accessibility + coach cohorts |
| 6 | Wave 2 analysis | Final survey + follow-up interviews; NPS |
| 7–8 | Health-app hardening | Chase rare HealthKit/recovery/timezone edge cases across devices + OS versions; verify empty/error states (T21 medium) |
| 9 | Regression | Full device pass on oldest supported hardware + latest OS; performance (T10 Instruments checklist) |
| 10 | Go/No-Go | Evaluate against the framework below; make the call |

---

## 5. Go / No-Go criteria

Ship only when **all** are true: crash-free > 99.5% (≥1,000 sessions); core-flow
completion > 80%; NPS > 30; **zero P0 and zero P1**; no data-loss/privacy issues;
App Store guideline pass (T21/T23); acceptable performance on the oldest device.

Yellow (ship, fix in 1.0.1): minor UX confusion off the core path; P2s < 10% of
users; NPS 20–30; polish. Red (do not ship): crash-free < 99%; any P0; data loss;
privacy gap; NPS < 0; Beta App Review rejection.

---

## 6. First TestFlight build checklist

- [ ] **Bundle id decided** and consistent across app, entitlement/AASA appIDs,
      App Store Connect, and the APNs topic (`APNS_BUNDLE_ID`) — the T21 High
      finding (`com.bhagyesh.Atlas.dev` vs the server's `com.bhagyesh.Atlas`).
- [ ] App record created in App Store Connect (Health & Fitness category).
- [ ] Version 1.0, **build number incremented** (CI can auto-bump).
- [ ] Signing: Apple Distribution cert + App Store provisioning profile with
      Push, HealthKit, Sign in with Apple, App Groups, Associated Domains.
- [ ] `ITSAppUsesNonExemptEncryption = NO` (done, T21) → no per-upload prompt.
- [ ] Archive (Release) uploads cleanly via Xcode Organizer or CI; dSYMs included.
- [ ] **Demo account** filled in App Review notes (Sign in with Apple gate — T23
      2.1 risk) + "Apple Health/notifications optional, can be skipped."
- [ ] Privacy nutrition labels entered to match the manifest (T22 reconciliation).
- [ ] **Privacy Policy URL live** (`/privacy`) — deploy AtlasCoach first.
- [ ] Per-build "What to Test" written for each group.
- [ ] `COACH_API_URL` points at production so coach/social + push triggers work.

---

## 7. TestFlight CI lane (extends T11's `build-test.yml` — optional)

T11 shipped an unsigned build+test workflow. A signed TestFlight upload is a
separate, manually-triggered workflow so it never runs on every push. Add
`.github/workflows/deploy-testflight.yml` when ready:

- Trigger: `workflow_dispatch` (manual) or a `v*` tag.
- Steps: select Xcode → import an **App Store Connect API key** (App Manager role)
  → `xcodebuild archive` (Release, signed) → `xcodebuild -exportArchive` with an
  `app-store` export options plist → upload via `xcrun altool`/`notarytool` or
  `fastlane pilot`.
- Required repo secrets: `APP_STORE_CONNECT_API_KEY_ID`,
  `APP_STORE_CONNECT_API_ISSUER_ID`, `APP_STORE_CONNECT_API_KEY_CONTENT` (.p8),
  and the signing cert/profile (`CERTIFICATE_P12`, `CERTIFICATE_PASSWORD`,
  `PROVISIONING_PROFILE`).

For a solo dev's first few builds, uploading from **Xcode Organizer** is simpler
and lower-risk than wiring signing secrets into CI — automate once the cadence
(every 90 days per TestFlight expiry) justifies it.

---

*Feed the Go/No-Go outcome and NPS/quotes back into the release-review (T21) and
the App Store description (T23) before submitting for full App Review.*
