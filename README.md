# Platón — native iOS app (scaffold)

Platón is a private, on-device fitness companion: nutrition, hydration,
workouts, progress, and check-ins. No accounts, no server, no analytics.
All data lives on the device only, in SwiftData.

This scaffold was ported from the verified web prototype (v.1–v.124).
It is a **scaffold, not a finished app**: it opens to the five tabs with
real logic and real bundled data, and the remaining features are honest
stubs (see [STATUS](#status) below). **Nothing in this scaffold has ever
been compiled** — there is no Mac/Xcode in the build environment it was
written in. The first GitHub Actions run is the first compile.

- **Repo:** https://github.com/micpas11/platon-app
- **App name:** Platón
- **Bundle ID:** `com.platon.app` (proposed — see below)
- **Deployment target:** iOS 17
- **Language:** Swift (SwiftUI + SwiftData). The project file pins
  `SWIFT_VERSION: "5.0"`; the code is written to compile under Swift 5
  and Swift 6 alike. Bumping the pin to 6.0 later needs no code change.

## Bundle ID — why `com.platon.app`

The bundle ID is the app's App Store identity; it has nothing to do with
the GitHub owner or repo name, so it does not need to contain `micpas11`.
`com.platon.app` is short, matches the app name, and was the proposed ID
from the start. If you would rather use something else (for example a
personal reverse-domain ID), change exactly one line in `project.yml`:

```yaml
PRODUCT_BUNDLE_IDENTIFIER: com.platon.app
```

Do that **before** the first install if you want to change it — changing
the bundle ID later makes iOS treat it as a different app, and on-device
data does not carry over.

## Uploading this scaffold to GitHub (web UI, no git CLI)

The repo already exists at https://github.com/micpas11/platon-app.
Upload the contents of the `native-app/` folder (not the folder itself)
so the repo root looks like this:

```
project.yml
generate.sh
README.md
.gitignore
.github/workflows/ios-build.yml
Platon/...
PlatonTests/...
```

Steps:

1. Open https://github.com/micpas11/platon-app in Chrome or Edge.
2. Click **Add file → Upload files**.
3. Drag the **contents** of `native-app/` into the upload area — drag
   the folders (`.github`, `Platon`, `PlatonTests`) and the loose files
   together. The web UI preserves folder structure when whole folders
   are dragged in. If your browser flattens the drag, upload folder by
   folder instead: open each folder on GitHub first (create it with
   **Add file → Create new file** if needed), then drag that folder's
   files in.
4. Wait for every file to show "ready", write a commit message like
   `Initial Platón native scaffold`, choose **Commit directly to the
   `main` branch**, and click **Commit changes**.
5. The workflow starts automatically on push to `main`. Watch it at
   https://github.com/micpas11/platon-app/actions

Upload facts, checked before delivery:

- **No symlinks** anywhere in the tree (web upload cannot represent them).
- **Largest single file: `Platon/Resources/foods.json`, 6.1 MB** —
  well under GitHub's 100 MB per-file web-upload limit. The food
  dataset is a single JSON file; no split/loader was needed.
- **Total size ≈ 50 MB**, mostly the 132 exercise thumbnail images.
  That is fine for the web UI, but it is a lot of files to drag at
  once — if the browser upload struggles, upload in two batches
  (everything except `Platon/Resources/Thumbnails/`, then the
  thumbnails folder on its own).

Alternative: install [GitHub Desktop](https://desktop.github.com/) on
Windows, clone https://github.com/micpas11/platon-app, copy the
`native-app/` contents into the clone, and commit + push from there.
Same result, no browser-upload juggling.

**Do not commit the generated `Platon.xcodeproj/`** — `.gitignore`
excludes it. CI regenerates it from `project.yml` on every run.

## Getting the build onto your iPhone (Windows + free Apple ID)

Every push to `main` builds an **unsigned** IPA on a GitHub macOS
runner and uploads it as the artifact **`platon-app-unsigned-ipa`**.

### 1. Download the IPA

1. Open https://github.com/micpas11/platon-app/actions and open the
   latest **iOS unsigned build** run (green check = success).
2. At the bottom, under **Artifacts**, download
   **`platon-app-unsigned-ipa`**. It arrives as a `.zip` — unzip it
   to get `platon-app-unsigned.ipa`.
3. If a run is red, open its log first — the usual causes are an
   Xcode-version retirement on the runner image (bump `xcode-version`
   in `.github/workflows/ios-build.yml`) or a compile error (fix the
   Swift, push again; each push is a fresh build).

### 2. Install AltServer on Windows (one time)

AltStore sideloads apps using your free Apple ID. AltServer runs on
the PC and talks to the phone over Wi-Fi.

1. Download **iTunes and iCloud directly from Apple** (apple.com),
   **not** the Microsoft Store versions — the Store versions do not
   work with AltServer.
   - iTunes: https://www.apple.com/itunes/download/ (or the direct
     Apple download page for Windows)
   - iCloud: https://support.apple.com/en-us/108047
2. Download **AltServer** from https://altstore.io/ and install it.
3. Plug the iPhone in with a cable once, open iTunes, and turn on
   **Wi-Fi sync** for the phone. After that, cable is not needed.
4. In the Windows system tray, open AltServer → **Install AltStore**
   → choose your iPhone. Sign in with your **Apple ID** (the same one
   on the phone). If you use two-factor authentication, AltStore may
   ask for an **app-specific password** — create one at
   https://appleid.apple.com under Sign-In and Security →
   App-Specific Passwords. AltServer stores it locally on your PC
   only; it is never put in this repo.

### 3. Install Platón

1. On the iPhone, open **AltStore → My Apps → +** (top left), pick
   `platon-app-unsigned.ipa` (via Files, or AirDrop/share it to the
   phone first). AltStore signs it with your free Apple ID and
   installs it.
2. First launch: iOS may ask you to trust the developer certificate
   under **Settings → General → VPN & Device Management**.

### 4. Free Apple ID limits (these are Apple's rules, not bugs)

- **7-day certificate.** The app stops opening 7 days after install
  unless refreshed. AltStore refreshes automatically in the
  background whenever the phone is on the same Wi-Fi as the PC with
  AltServer running (it also refreshes on the same Wi-Fi network
  without the cable). Keep AltServer running on the PC and open
  AltStore on the phone occasionally; a manual refresh is
  **AltStore → My Apps → Refresh All**.
- **3-app limit.** A free Apple ID can have at most 3 sideloaded apps
  installed at once (AltStore itself counts as one, so effectively 2
  others). If an install fails with an app-limit error, remove
  another sideloaded app first.
- **No HealthKit.** A free Apple ID cannot carry the HealthKit
  entitlement, so Apple Health sync/steps import is honestly
  **not connected** in this build (see below). Everything else works.

### 5. Pushing updates

Edit the code, upload the changed files to
https://github.com/micpas11/platon-app (web UI or GitHub Desktop),
push to `main` — each push produces a new `platon-app-unsigned-ipa`
artifact. Download it and install over the existing app in AltStore;
on-device data is preserved across updates with the same bundle ID.

## Apple Health / HealthKit — limitation and upgrade path

In this build HealthKit code exists (`Platon/Services/HealthKitService.swift`)
but is **not entitled and always reports "not connected"**, with that
state shown honestly in the UI (Steps row, Recovery section). That is
deliberate: a free Apple ID cannot hold the `com.apple.developer.healthkit`
entitlement, and an entitled-but-unsigned build would fail.

**The exact one-step change when a paid Apple Developer Program
account ($99/yr) exists later:**

1. In `project.yml`, add the HealthKit capability to the `Platon`
   target (an `entitlements:` file containing
   `com.apple.developer.healthkit = YES`), add the
   `NSHealthShareUsageDescription` and `NSHealthUpdateUsageDescription`
   keys to the target's `info` properties, and switch the workflow to
   the signed TestFlight job sketch already present (commented out) at
   the bottom of `.github/workflows/ios-build.yml`.
2. Then `HealthKitService` starts returning real authorization state
   with no code change — the call sites already handle all three
   states (connected / denied / unavailable).

Until then, do not add an entitlements file: it will break the
unsigned build.

## How the build works (no Mac needed)

```
push to main
  → GitHub Actions, runs-on: macos-26, Xcode pinned to 16.4
  → ./generate.sh            (brew install xcodegen; xcodegen generate)
  → xcodebuild build, CODE_SIGNING_ALLOWED=NO   (unsigned .app)
  → xcodebuild test on simulator (non-blocking: a red test run is
    visible in the log but does not hide the IPA)
  → .app packaged into Payload/*.ipa, uploaded as platon-app-unsigned-ipa
```

The signed TestFlight job at the bottom of the workflow is a
commented-out sketch only — it is disabled (`if: false`) and needs a
paid account plus repository secrets before it can run.

## STATUS

### Fully ported (code + bundled data + logic)

- **Five tabs, in order:** Hydration, Nutrition, Dashboard, Workout,
  Progress. Dashboard checklist is exactly Weight / Workout /
  Nutrition (no Cardio row). Every day/section starts collapsed;
  every tab is built to fit one iPhone window.
- **Design rules:** Liquid Glass Light (default) / Dark / System only;
  16px body type scale (hero 34px); one shared component per
  hierarchy (cards, tiles, chips, sheets); opaque sheets; macro
  colors from one fixed set with carbs and fat clearly distinct.
  Launch screen: philosopher avatar fade + laurel-style "Platón",
  ~1.2s, tap to skip, reduced-motion fade, once per launch.
- **SwiftData models (14, all empty on first launch):** Profile,
  WeighIn, FoodEntry, FavoriteFood, CustomFood, SavedMeal, Recipe,
  WorkoutSession, ActivityLog, HydrationEntry, CustomDrink,
  CycleState, ProgressPhotoSet, CheckInRecord. No sample data anywhere.
- **Profile setup:** two steps; sex Female/Male only (required);
  height in feet+inches (or cm); optional first-name box with no
  "(optional)" wording; goal + pace; "Set up later" leaves the app
  fully usable.
- **Logic (pure Swift, `Platon/Logic/`, 63 unit tests in
  `PlatonTests/LogicTests.swift`):** TDEE — Mifflin-St Jeor ×
  activity picker blended 50/50 with a trailing-28-day
  recency-weighted (1.0 → 0.25) measured-activity window (logged
  cardio calories + steps at 0.0004 kcal/step/kg), ±15% cap, fewer
  than 7 active days → picker-only fallback with the honest label;
  weight rolling averages, Weight Change table (logged days only),
  Weight Confidence; streaks; progressive-overload arrows
  (+5 lb machines / +2.5 lb dumbbells, rep-range rules); mesocycle
  engine (5 hard weeks default, deload 100% weight / 60% reps /
  67% sets, DST-safe calendar math); weekly check-in verdicts
  (±0.2 lb tolerance, ±150 kcal step); bar scale (100% = top of
  range); unit conversions incl. the serving-weight bridge (never
  guessed); micro-consumption averages; Quick Optimizations plateau
  check (every 4th completion, per-exercise Confirm / Keep as is);
  cycle phase prediction (logged lengths only); DEXA countdown.
  Steps contribute only from steps actually logged — never guessed.
- **Food database (bundled):** 23,216 entries in a single
  `foods.json` (401 seed + 24,505 harvest, deduped), searched with
  exact/starts-with first, then favorites → often-logged →
  relevance → alphabetical. Live Open Food Facts lookup runs at
  runtime over URLSession with the embedded set as offline fallback
  and an honest "unavailable" message. Unit picker on every food
  selection; gram ↔ serving conversion only when a serving weight
  is set. Custom foods (serving size, optional serving weight in
  grams, never guessed), saved meals, recipes, Quick Log, barcode
  manual entry, Copy/Delete swipe actions, Copy Meals / Save Meal,
  Display Settings, Full Breakdown with "not listed" (never zero)
  for missing nutrients.
- **Exercise library (bundled):** 191 exercises in `exercises.json`
  with equipment, muscles, and instructions; 49 with verified video
  URLs, the rest show "no video tutorial yet" — no video URL was
  invented. RDL entries are included (Romanian Deadlift, Dumbbell
  Romanian Deadlift) with no blanket ban; the Smith Machine RDL and
  Landmine RDL variants are excluded. Text search included.
  132 exercises have the philosopher-avatar thumbnail wired by
  exact-name mapping; the other 59 show the gold icon placeholder.
  No new images were generated.
- **Workout logging:** live session with set-type picker (Working /
  Warmup / Drop Set / Light / Deload with W/D/L badges; warmup and
  light/deload sets excluded from working volume and PRs), Previous
  column, effort popup, rest wheel picker, auto rest bar, notes +
  notes history, swap exercise, supersets, overload arrows,
  mesocycle deload/Peak guidance with AMRAP + Epley estimated 1RM,
  post-workout wrap-up. Rest days offer exactly Add workout + Add
  activity; Other cardio asks "What was it?" first, then Duration,
  then Calories, and the typed label is used everywhere.
- **Cycle tracking:** opt-in, off by default, and every cycle
  surface appears only when profile sex is Female (hidden when Male
  or unset, state preserved). Discreet mode, predictions only after
  ≥2 logged cycles, honest "log another" states.
- **Hydration:** 128 oz default goal (editable), bundled + custom
  drinks (custom drinks deletable), log with tap-to-edit and
  swipe-delete, day pager with honestly empty past days, one "oz to
  go" figure.
- **Progress:** goal card, expandable Weight / Nutrition / Workouts,
  Weight Change table, Weight Confidence with explanation, TDEE /
  streak / average-calorie tiles each with a ⓘ explainer built from
  live values, Micro Consumption (8 micros, pick up to 4), vertical
  Bonus Tracking stack, Progress Entries, Recovery section gated
  behind the Health sync setting.
- **Legal drafts** (Settings, bottom; all marked Draft, lawyer
  review still needed before any App Store submission): Privacy
  Policy, Terms of Service, Health Disclaimer. Contact email is a
  `[contact email to be added]` placeholder — no address invented.
- **Data export:** CSV, one file per section, Excel-compatible,
  headers-only when a section is empty.
- **App icon:** the philosopher avatar, generated into a full
  AppIcon set from the existing avatar artwork
  (`Platon/Resources/AppIcon/icon-source.webp`, the untouched
  source). No new artwork.

### Honest stubs (present, plainly labeled, no fake behavior)

- **Barcode camera scanning** — manual barcode entry works (exact
  lookup against the bundled set); the camera viewfinder is an
  honest "not yet implemented in this build" stub.
- **AI Scan** — honest not-yet messaging; never fabricates a result.
- **Photo + tape flow** — capture-only flow with the plain
  "no body-fat estimate is computed" statement; camera capture is a
  stub, tape entry and history work on-device.
- **Ask the Philosopher** — keyword-matched answers in the
  philosopher voice, no network, no AI; RDL questions get normal
  guidance, DEXA results are never predicted, pain questions defer
  to a clinician.
- **Apple Health sync / steps import** — not connected (free-ID
  limitation above); the UI says so instead of showing fake data.
- **Live Open Food Facts results** — the code path exists and is
  sequenced/debounced with fallback, but a live fetch has never
  succeeded from the sandbox this scaffold was written in; the
  first real-phone run is the first real test.
- **Exercise videos** — 49 verified links open in the system
  browser; everything else is an explicit "no video tutorial yet".

### NOT verified — read before trusting the first build

- **Nothing here has been compiled.** No Swift/Xcode toolchain
  exists on the machine this scaffold was written on. The first
  GitHub Actions run is the first compile; expect fixable errors
  (most likely candidates: SwiftData enum storage in `Models.swift`,
  `Chart` over `@Model` objects, the `alert(presenting:)` overload
  in HydrationView, sheet stacking search → Add Food, and the
  WrapUp → Quick Optimizations sheet handoff). Each is a normal
  first-build fix, not a design problem.
- **No test has been run.** The 63 XCTest cases are written with
  hand-computed expected values (cross-checked in Python during
  writing) but have never executed.
- **No device test of any kind:** barcode camera decode, live OFF
  lookup on a real connection, photo capture, HealthKit states,
  AltStore install/refresh behavior, and the 7-day refresh cycle
  are all unproven until run on a real iPhone.
- **Assumptions flagged in code comments** (all in `Platon/Logic/`
  headers): macro-split formula; Weight Confidence gap/recency/
  fluctuation point tables; plateau-detection struct shape; cycle
  phase defaults (28-day fallback, luteal past cycle length);
  `CyclePhase2` naming (it collides with the mesocycle `CyclePhase`
  — a rename cleanup, not a behavior issue).

## Project layout

```
project.yml                  XcodeGen definition (no checked-in .xcodeproj)
generate.sh                  brew install xcodegen && xcodegen (run by CI)
.gitignore                   excludes DerivedData, build/, *.xcodeproj
.github/workflows/ios-build.yml   unsigned IPA build + commented TestFlight sketch
README.md                    this file

Platon/
  App/
    PlatonApp.swift          entry point, SwiftData container, launch screen
    MainTabView.swift        5 tabs: Hydration, Nutrition, Dashboard, Workout, Progress
  Design/
    Design.swift             type scale, Liquid Glass tokens, shared components
  Models/
    Models.swift             14 SwiftData models
  Logic/                     pure functions + tests' expected values live here
    TDEE.swift  WeightLogic.swift  Streaks.swift  Overload.swift
    Mesocycle.swift  CheckIn.swift  BarsAndConversions.swift
    Micros.swift  QuickOptimizations.swift  CycleLogic.swift  DEXALogic.swift
  Data/
    FoodDatabase.swift  ExerciseLibrary.swift  ThumbnailMap.swift
  Services/
    OpenFoodFactsService.swift  HealthKitService.swift  CSVExportService.swift
  Views/
    DashboardView.swift  NutritionView.swift  HydrationView.swift
    WorkoutView.swift  ProgressView.swift  SettingsView.swift
    Sheets/  FoodSearchView, AddFoodView, ProfileSetupView, LegalView,
             CycleViews, PhotoTapeStubView, PhilosopherStubView,
             ExportView, WrapUpView, QuickOptimizationsView
  Resources/
    foods.json               23,216 entries (single file, 6.1 MB)
    exercises.json           191 entries
    thumbnailMap.json        132 exercise-id → thumbnail mappings
    beverages.json           16 generic drinks
    Thumbnails/              132 avatar photos (.webp)
    Assets.xcassets/         AppIcon.appiconset, philosopher.imageset, AccentColor
    AppIcon/icon-source.webp avatar source for the icon (documentation)
    Legal/                   privacy-policy.md, terms-of-service.md,
                             health-disclaimer.md (drafts)

PlatonTests/
  LogicTests.swift           63 XCTest cases, one class per Logic file
```

## Privacy

All user data is stored on-device only via SwiftData. There are no
accounts, no network calls except the optional live Open Food Facts
search (a public food database, query text only, no identity), no
analytics, no third-party SDKs, and no sample or seeded personal data.
A fresh install starts completely blank.
