# Atlas Accessibility Audit — T4

Audit date: 2026-07-16  
Scope: iPhone app; Home dashboard, meal logging including photo estimation,
active strength workout, and Activity history. Fundamentals (onboarding,
authentication, and Settings) remain part of the release-wide T21 audit.

## Evidence and method

- Static source audit of the four flow directories plus `RootView.swift`.
- Baseline counts: 44 Swift view files, 286 explicit fixed-size system-font
  sites across 38 files, and only 5 files with an accessibility modifier.
- Control review for semantic labels, values, traits, alternative actions,
  hit regions, Dynamic Type reflow, color-only meaning, and Reduce Motion.
- An `XCUIAccessibilityAudit` smoke test is added by this task. Because this
  project must not use a simulator, live Inspector, VoiceOver, Voice Control,
  Smart Invert, and 200%/310% Dynamic Type passes remain named physical-device
  release checks; static inspection alone is not evidence for an App Store
  accessibility claim.

## Findings before remediation

| Severity | Screen / task | Category | Finding | Required regression check |
|---|---|---|---|---|
| 🔴 Critical | All four flows | Larger Text | `Theme.Font` used fixed point sizes, so its hundreds of consumers did not follow Dynamic Type. | XCUITest `.dynamicType` plus physical-device checks at 200% and AX5. |
| 🔴 Critical | Home recovery metrics | VoiceOver / Voice Control | Three metric cubes were activated by one unlabeled `onTapGesture`; individual values, units, trends, and action were not exposed as controls. | Auto Navigate and eyes-free dashboard completion. |
| 🔴 Critical | Meal photo result | VoiceOver / hit region | The ±10 g controls were 28×28 icon-only buttons without contextual labels; repeated rows were indistinguishable. | `.sufficientElementDescription`, `.hitRegion`, and Voice Control by name. |
| 🟠 High | Main navigation | VoiceOver / state | The custom tab bar relied on visual selection and a red badge; selected state and notification count were not announced. | `.trait`, VoiceOver order, and Differentiate Without Color. |
| 🟠 High | Active workout | VoiceOver | Close/minimize, previous/next exercise, remove set, and plate increment/decrement controls were icon-only or lacked exercise/set context. | Eyes-free add-set and workout-finish pass. |
| 🟠 High | History | VoiceOver | Filter selection, dismiss-link banner, link-workout action, and dense workout cards lacked explicit state/context; title truncation was forced. | Filter/history navigation using VoiceOver and `.textClipped`. |
| 🟠 High | Four flows | Larger Text | Fixed-height cards and horizontal value rows can clip after fonts begin scaling; key controls need adaptive axes or bounded hero typography. | 200% and AX5 screenshots on smallest supported iPhone. |
| 🟡 Medium | Home and history | Differentiate Without Color | Trends, workout types, and selected filters use color heavily, though arrows/icons/text provide partial redundant cues. | Differentiate Without Color physical-device pass. |
| 🟡 Medium | Animated flows | Reduced Motion | Several custom spring/slide/scale transitions do not consult Reduce Motion. Meal analysis already contains a positive Reduce Motion implementation. | Reduce Motion physical-device pass. |
| 🟢 Low | Data-rich cards | VoiceOver verbosity | Uncurated child elements create many swipe stops; metric/workout cards should expose concise identity/value with optional actions. | Auto Navigate reading-order review. |

## Strengths retained

- ✅ Native `Button`, `Toggle`, `TextField`, `List`, alerts, and navigation are
  used extensively, preserving system traits and keyboard activation.
- ✅ Destructive workout deletion and discard actions require confirmation.
- ✅ Meal analysis already reacts to Reduce Motion.
- ✅ Workout history already exposes swipe actions through native `List` rows.
- ✅ The dark interface uses text/icons alongside most metric colors.

## Nutrition Label decision

Do not claim a feature solely from this code audit. After remediation, the
candidate declarations are VoiceOver, Voice Control, Larger Text, Sufficient
Contrast, Dark Interface, Differentiate Without Color Alone, and Reduced
Motion, but each requires successful completion of every common task on a
physical device. Captions and Audio Descriptions are not applicable to these
four flows and must not be claimed as support.

## T4 remediation completed

- `Theme.Font` now uses `UIFontMetrics` relative curves and computed fonts, so
  existing Atlas typography responds when the content-size category changes.
- Recovery metrics reflow vertically at accessibility sizes and expose concise
  label/value/trend/action semantics.
- Meal type state, photo purpose, Smart Invert behavior, and contextual ±10 g
  controls are exposed; gram buttons meet the 44-point hit target.
- The custom tab bar announces selection and unread count, supplies Voice
  Control input names and Large Content Viewer content, and gates motion.
- Active workout navigation, set deletion, repetition, plate, warmup, and
  each-hand controls have contextual names; the plate grid reflows to two
  columns to preserve 44-point controls.
- History filters announce selection, dense cards have concise workout
  summaries, and linking/dismiss actions are named.
- `AtlasUITests/AccessibilityAuditTests.swift` compiles into the UI-test target
  and calls `performAccessibilityAudit(for: .all)` with continued failures.
- Generic physical-iOS app build and UI-test build-for-testing both succeeded.

## Physical-device release checklist

- Complete each scoped task with VoiceOver and then Voice Control.
- Verify default, 200%, and AX5 text sizes without clipping or lost controls.
- Run Accessibility Inspector audit and Auto Navigate on every distinct state.
- Verify dark mode with Smart Invert, Increase Contrast, Differentiate Without
  Color, Reduce Transparency, and Reduce Motion.
- Verify keyboard focus and activation on iPad before any cross-device claim.
