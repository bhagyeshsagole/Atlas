# Atlas — Developer Navigation Map

## Architecture Overview

Atlas is an iOS 26 SwiftUI app using:
- **`@Observable`** (not `@ObservableObject`) throughout
- **Supabase** for persistence (RLS-protected)
- **HealthKit** for passive health data
- **Anthropic Claude Sonnet 4.5** for AI insights
- **Liquid Glass** design system (iOS 26 APIs)

---

## Tab Structure

| Tab | Entry View | Notes |
|-----|-----------|-------|
| Home | `Atlas/Views/Home/HomeView.swift` | Health metrics, AI insight card |
| Activity / Log | `Atlas/Views/Log/LogView.swift` → `ActivityFeedView` | Workout feed + template launcher |
| Progress | `Atlas/Views/Progress/ProgressView.swift` | Monthly calendar, category cards |
| Library | `Atlas/Views/Library/ExerciseLibraryView.swift` | Exercise library + custom exercise creation |
| Profile | *(not yet built)* | — |

---

## Monthly Progress Calendar UI

**Primary file:** `Atlas/Views/Progress/ProgressView.swift`

**Data layer:** `Atlas/ViewModels/ProgressViewModel.swift`

### Layout structure (as of redesign, 2026-03-29)

```
monthCalendarCard()
├── calendarHeader()          — month title + streak pill + share icon
├── Divider
├── summaryPillsRow           — Total | Lifts | Runs | Other (numeric pills)
├── Divider
├── weekdayHeaderRow          — M T W T F S S  Wk  (index-keyed, no duplicate-key bugs)
├── calendarGridWithStreak()  — per-row: 7 day cells + 1 streak dot (aligned)
│   └── dayCell()             — day number + activityIndicator()
│       └── activityIndicator()
│           ├── 1 workout  → icon dot in tinted circle
│           ├── 2 workouts → two colored dots
│           └── 3+ workouts → primary dot + "+N" label
└── monthNavFooter            — Prev | Today | Next (plain buttons, hairline dividers)
```

### Key design decisions
- **Streak is per-row, not a side rail** — each week row has a `streakDot()` at the right
  aligned with the grid row, not floating as a separate column
- **Summary line replaced by pills** — `summaryPillsRow` with dividers between each metric
- **Share button** is a borderless plain icon (not `.glass` button) to reduce visual weight
- **Weekday labels** use `(id: Int, text: String)` tuples to avoid SwiftUI duplicate-key warnings on "T"/"S"
- **Day cell** uses a single `.overlay` for today/selected border (no double-overlay artifacts)
- **Future days** at 38% opacity

---

## Services

| Service | File | Purpose |
|---------|------|---------|
| `ExerciseService` | `Atlas/Services/ExerciseService.swift` | Exercise library, template CRUD |
| `WorkoutFeedService` | `Atlas/Services/WorkoutFeedService.swift` | Activity feed, HealthKit sync trigger |
| `HealthKitService` | `Atlas/Services/HealthKitService.swift` | HK data reads |
| `HealthKitSyncService` | `Atlas/Services/HealthKitSyncService.swift` | Writes HK workouts to Supabase |
| `AIService` | `Atlas/Services/AIService.swift` | Anthropic Claude Sonnet 4.5 daily insights |
| `ClaudeProxyClient` | `Atlas/Services/ClaudeProxyClient.swift` | Shared Supabase Edge Function client for Claude text/vision requests, auth refresh, retry, and typed errors |
| `ErrorMonitoring` | `Atlas/Services/ErrorMonitoring/` | Provider-neutral nonfatal reporting; DEBUG NoOp, Release sanitized Supabase inserts |
| `ReviewPromptManager` | `Atlas/Services/ReviewPromptManager.swift` | Version/cooldown/session/positive-moment gated StoreKit review requests |

## Preview support (DEBUG only)

| File | Purpose |
|------|---------|
| `Atlas/PreviewSupport/AtlasPreviewFixtures.swift` | Shared deterministic fixture factories used by previews and tests |
| `Atlas/PreviewSupport/AtlasPreviewEnvironment.swift` | Disables live Supabase, HealthKit, thumbnails, and async loads in previews |
| `Atlas/PreviewSupport/HomeNutritionPreviewMatrix.swift` | Home/Nutrition loaded, loading, empty, partial, long-text, and Dynamic Type previews |

## Debug support (DEBUG only)

| File | Purpose |
|------|---------|
| `Atlas/DebugSupport/DebugMenuTrigger.swift` | Physical shake responder and SwiftUI sheet trigger |
| `Atlas/DebugSupport/DebugMenuView.swift` | Auth, widget, notification, preferences, Claude proxy, and Spotlight controls |
| `Atlas/DebugSupport/DebugActions.swift` | Atlas-specific async debug actions and local notification fixtures |
| `Atlas/DebugSupport/DebugClaudeProxyLog.swift` | Bounded sanitized Claude request/response record model |

## Root rendering and performance

- `MainTabView` uses the system `TabView` for tab lifetime/identity while retaining the custom Atlas bar.
- Badge/banner observation is scoped to `MainTabBarOverlay` and `MessageBannerHost`.
- Home template collection observation is scoped to `HomeTemplateGroupsContent`.

## Continuous integration

- `.github/workflows/build-test.yml` runs an unsigned app build and `AtlasTests` on every push/PR.
- `docs/CI.md` documents runner/Xcode behavior and intentionally excluded distribution work.

## Just-in-time permissions

- `Atlas/Services/MealPermissionManager.swift` centralizes meal camera and voice-dictation authorization state, requests, and Settings routing.
- `Atlas/Views/Nutrition/MealPermissionPrimingView.swift` explains the benefit before camera, speech-recognition, or microphone system prompts appear.

## What’s New

- `Atlas/Services/WhatsNewService.swift` contains version tracking and local release content.
- `Atlas/Views/WhatsNewView.swift` presents update highlights once per marketing-version bump after startup navigation settles.

## User feedback

- `Atlas/Views/Profile/FeedbackFormView.swift` is reachable from Settings and collects category, sentiment, and a privacy-scoped message.
- `Atlas/Services/FeedbackService.swift` submits authenticated feedback directly to Supabase and routes positive moments through the smart review policy.

---

## Models

| Model file | Key types |
|-----------|----------|
| `Atlas/Models/ExerciseModels.swift` | `Exercise`, `WorkoutTemplate`, `TemplateExercise`, `TemplateDetail`, `MuscleGroup` |
| `Atlas/Models/HealthModels.swift` | `HealthMetrics`, `WorkoutRow`, `HKWorkoutSummary` |
| `Atlas/Models/WorkoutFeedModels.swift` | `WorkoutFeedItem`, `RunStats`, `LiftStats` |

---

## Design Tokens — `Atlas/Utils/Theme.swift`

```
Theme.background       #1A1612  deep warm charcoal
Theme.accent           #C4956A  warm amber
Theme.accentRunning    #E8845A  warm orange
Theme.accentLifting    #D4A574  warm gold
Theme.accentSecondary  #F5F0E8  soft cream (primary text on dark)
Theme.textPrimary      #F5F0E8
Theme.textSecondary    #A39888  warm gray

Theme.Spacing: xxs=4 xs=8 sm=12 md=16 lg=24 xl=32 xxl=48
Theme.Radius:  sm=10 md=16 lg=24 xl=32
```

---

## Migrations

All Supabase migrations live in `supabase/migrations/`.

| File | Purpose |
|------|---------|
| `20260329000000_drop_old_schema.sql` | Clears previous schema |
| `20260329010000_atlas_core_schema.sql` | Full schema: users, workouts, exercises, sets, run_details, templates, health_metrics, pr_goals |
| `20260329020000_default_exercises.sql` | Seeds ~80 default exercises |
| `20260716010000_error_events.sql` | Insert-only, RLS-protected nonfatal diagnostics table |
| `20260718010000_feedback.sql` | Insert-only, authenticated user feedback and support queue |
