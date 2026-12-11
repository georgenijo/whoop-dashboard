# Xcode Cloud — Coach iOS

Native verification and TestFlight delivery run in Xcode Cloud. GitHub's web CI does not compile Swift or prove that an iOS build shipped.

## Versioned configuration

`ci/workflows.json` is the source of truth for the managed workflow fields and concrete compatible toolchain IDs. The current pin is Xcode 27.2 (`27B52`) on macOS Golden Gate 27.2.1 (`26B131`), with the iPhone Duo iOS 27.2 simulator. The runtime ID is device-specific (`com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4`): Apple lists the generic 27.2 runtime for Duo too, but the cloud runner rejects that pair as incompatible. Catalog membership alone does not prove a destination can execute; require a passing native run.

| Workflow | Starts | Required action |
|---|---|---|
| Beta | Changes under `apps/ios` on `main` | Archive Coach for internal TestFlight |
| Verify | PRs targeting `main` with changes under `apps/ios`; daily on `main` at 07:00 UTC | Test Coach on the Duo simulator |

The daily run exercises the shared toolchain even when no source changes. A retired pin can fail before Apple creates any build actions; a failed daily run is a release-health signal. This detects retirement after it occurs, within roughly a day, rather than predicting Apple's retirement dates. Inspect `Coach | Verify` as part of native PR readiness; this setup does not change GitHub branch protection.

## Inspect and repair

Use an existing App Store Connect API key through environment variables `ASC_KEY_ID`, `ASC_ISSUER_ID`, and optionally `ASC_KEY_PATH`. The default key location is `~/.appstoreconnect/private_keys/AuthKey_<key-id>.p8`. Keep credential files outside this repository. `uv` installs the script's isolated JWT dependency; no project dependencies or GitHub secrets are required.

From the repository root:

```sh
uv run --env-file /absolute/path/to/private/asc.env scripts/ios-cloud.py doctor
uv run --env-file /absolute/path/to/private/asc.env scripts/ios-cloud.py plan
uv run --env-file /absolute/path/to/private/asc.env scripts/ios-cloud.py apply
```

`doctor` is read-only: exit 0 means the managed configuration matches; exit 1 means drift; exit 2 means configuration/API validation failed. `plan` prints the proposed changes without writing. Only `apply` changes Apple configuration, and it verifies the result with a fresh read. It does not start or distribute a build.

The tool checks app/product/workflow ownership, repository identity, catalog availability, Xcode/macOS compatibility, and the Duo runtime before writing. It preserves unrelated existing workflow settings and actions. Ambiguous workflow/action matches require manual investigation. Beta's existing TestFlight post-action and `Internal` group distribution remain configured in Apple's UI; the public workflow API does not expose them.

When a pin retires:

1. Inspect Apple's supported Xcode catalog and compatible macOS versions; select an explicit stable pair with a Duo runtime. Avoid `Latest` aliases.
2. Update the IDs, names, build versions, and runtime in the manifest on a PR. Run the offline tooling tests and native tests with the selected toolchain; obtain the required independent review.
3. Run `plan`, inspect it, then `apply` within the authorized release. Confirm `doctor` is healthy. Check both workflows, since they share the pins.
4. Run Verify on the PR/current main and Beta on the intended release revision. Verify the resulting commit, archive, and TestFlight state as described below.

Offline checks:

```sh
python3 -m unittest discover -s tests -p 'test_ios_cloud*.py' -v
sh -n apps/ios/ci_scripts/ci_post_clone.sh
python3 -m py_compile apps/ios/ci_scripts/build_notes.py
```

GitHub runs these checks on PRs and main without Apple credentials. They test reconciliation and failure behavior, not live Apple catalog availability.

## Project generation

`Coach.xcodeproj` is ignored and generated from `project.yml`. Xcode Cloud runs `ci_scripts/ci_post_clone.sh`, which checks the actual Xcode build against the manifest, installs XcodeGen if absent, and generates the project and shared scheme. The hook fails before compilation on a mismatched Xcode build. A dangling toolchain reference can prevent the hook itself from starting; use `doctor` and daily Verify to catch that case.

## "What's new" notes

When a new TestFlight build opens for the first time, the app shows a sheet listing the changes since the build the person last opened (Settings → About → What's new reopens the full list). The list is generated at archive time, not written by hand:

- `ci_post_clone.sh` runs `ci_scripts/build_notes.py` only when `CI_WORKFLOW` is `Beta` (and `CI_XCODEBUILD_ACTION`, when set, is `archive`). It writes `Resources/BuildNotes.json` before `xcodegen generate`, so the file is bundled. Verify never gets the file, so its tests never meet the sheet.
- The generator reads `git log --first-parent -- apps/ios` on the built commit (deepening a shallow clone once), drops `chore`/`docs`/`test(s)`/`ci`/`build`/`style`/`refactor` commits, merges and reverts (a reverted change disappears too), strips the conventional prefix and the trailing `(#123)`, and keeps the newest 30.
- It is best effort: any failure logs one `Build notes skipped: …` line, writes no file, and the build continues. A build without the file shows no sheet and no Settings row.
- The app remembers the newest change it has shown (`whatsNew.lastSeenChange` in UserDefaults). An unknown or missing value shows the newest six as "Recent changes". UI-test runs (`-COACH_UI_FIXTURES`) never show the sheet; a DEBUG run can preview it on fixture data with `-COACH_WHATS_NEW 1` after generating the file locally:

```sh
python3 apps/ios/ci_scripts/build_notes.py --repo . --out apps/ios/Resources/BuildNotes.json --build 999
(cd apps/ios && xcodegen generate)   # delete the file and regenerate when done
```

Commit subjects are the release notes, so write them for the person using the app.

## Delivery acceptance

For an iOS release, verify all of the following; a merged PR or green web build alone is insufficient:

- Native Verify tests passed for the intended revision/PR merge.
- Beta's source commit is the intended merged revision or a later `main` commit that contains it.
- Beta started actual build actions and its required archive succeeded.
- The uploaded TestFlight build finished processing and is ready for internal testing.
- The build is assigned to the existing `Internal` group. Do not infer distribution from archive success alone.

`scripts/ios-beta.py <merged-sha>` checks the second through fourth points in one step. It follows the oldest recent Beta run whose source commit contains the merged commit (its own, or a newer one: Beta has `autoCancel`, so a merge minutes after another cancels the earlier run). With none, it waits up to `--grace` (default 180 s) for Xcode Cloud's own run, and only then starts Beta on `main` after checking that `main` contains the commit. A run that ends `CANCELED` counts if its TestFlight build is `VALID` (often the case), is waited on if its build is still processing, and hands over to the newer containing run if it never produced a build. It waits until the build is `VALID` and prints the build number. Containment uses `git merge-base` in a checkout and GitHub's compare API in a `git archive` copy. It exits 1 on a failed run, failed processing or timeout (`--timeout`, default 3600s), and 2 on a credential or configuration error. Run it with the same `--env-file` as `ios-cloud.py`; the key is on the Mac mini at `~/.appstoreconnect/asc.env`. Unlike `ios-cloud.py`, it starts builds. It does not check the `Internal` group assignment.

If a run fails before starting, inspect the workflow's Xcode/macOS relationships and run `doctor` before retrying. Runs 42–44 in November 2026 failed with no actions and a null Xcode relationship after the old 26.4.1 pin disappeared from Apple's catalog.

## Identifiers and initial setup

- Bundle ID: `com.georgenijo.coach`
- Developer team: `P2U3P8B923`
- App Store Connect app: `6767579063`
- CI product and workflow identities: `ci/workflows.json`

Initial GitHub connection, signing, Beta archive, and TestFlight `Internal` post-action are configured through Xcode/App Store Connect. The reconciliation tool validates that existing Beta identity; it does not provision credentials, signing, or repository permissions. Generate the project locally with `xcodegen generate` in `apps/ios` before opening it. Export compliance is declared through `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption=NO` in `project.yml`.

Apple's included compute allowance is finite. The daily Verify run consumes native build minutes; monitor Xcode Cloud usage and adjust cadence intentionally if needed. Do not silently disable validation or change the internal distribution audience.

## Coach Lab

Coach Lab is a permanent side-by-side test app for trying changes before they reach Coach. It is the same source as Coach (the `CoachLab` target in `project.yml`, sharing one target template with `Coach`), bundle `com.georgenijo.coach.lab`, display name "Coach Lab", `COACH_LAB` compile condition, and a tinted "LAB" icon. It uses the production API and the same Apple ID, so it shows the same account. The server accepts `<APPLE_BUNDLE_ID>.lab` as an extra audience for native Sign in with Apple only.

Lab-only behaviour: `BuildVariant.isLab` is the one switch. Today it shows "Coach Lab · build N" in Settings → About, skips remote push registration, offers Settings → Devices → "Preview setup" (debug and Lab builds only), and draws Today's ground as a range: recovery in front, sleep and strain behind it (`TodayLandform.rangeIsOn`; `docs/decisions/2026-12-10-today-range-in-coach-lab.md`). A finger on that range reads every hill in one colour-coded line (`docs/decisions/2026-12-11-a-finger-on-the-range-reads-every-hill.md`). Push is skipped because the server sends with Coach's APNs topic (its bundle ID), which APNs rejects for the lab bundle; lab push needs a per-bundle topic on the server first.

Demo mode (Coach Lab only): the sign-in screen has a "Try the demo" button that starts the app with no Sign in with Apple and no real network. `DemoSession` (`Sources/Demo/DemoMode.swift`) switches `CoachApp` to an `APIClient` whose session is `UIFixtures.session`, so every request is answered in-process, as a brand-new person: no main device, nothing connected. "What do you wear?" runs through `DemoDeviceOnboardingActions`, which reuses `PreviewDeviceOnboardingActions` (no Whoop sign-in, no Health prompt) and records the choice in memory; the fixtures then report that device connected and main (Whoop shows the recovery score; Garmin shows the same score with "Calculated by Coach from Garmin."; Apple Health shows HRV and resting heart rate with no score, as a watch does in its first days). The demo also answers `/api/ios/sleep` and `/api/ios/strain` with a made-up month, so Today's range and the Sleep and Strain pages have something to draw. "I'll do this later" leads to Today's setup prompt, and Settings → Devices works against the same state, including switching the main device. HealthKit and push are never started in the demo. A small "Demo — fake data" label stays on screen, and Settings → "Leave demo" returns to sign-in and discards the state; the demo is not remembered across launches (`-COACH_DEMO 1` as a launch argument opens straight into it, for screenshots). All demo and fixture code sits under `#if DEBUG || COACH_LAB` (the "Try the demo" button under `#if COACH_LAB`), so the Coach Release build does not contain it; the scale and device-check fixtures stay DEBUG-only. To check, build Coach for Release and confirm `nm`/`strings` on the binary find no `DemoSession` or `FixtureProtocol`.

No Xcode Cloud workflow exists for Coach Lab yet, and `ci/workflows.json` / `scripts/ios-cloud.py` do not manage it. One-time manual step:

1. In App Store Connect, create the app record for bundle `com.georgenijo.coach.lab` (the API cannot create apps).
2. Add an Xcode Cloud workflow that builds the `CoachLab` scheme from branches and delivers to internal TestFlight.

Build locally (from `apps/ios`):

```sh
xcodegen
xcodebuild build -scheme CoachLab -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
```

Unit tests stay on the `Coach` scheme.
