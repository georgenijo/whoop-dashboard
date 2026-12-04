<!-- Brief for a ios-builder subagent. Spawn a general-purpose agent with this file as its prompt. Tools: Read, Edit, Write, Bash, Grep, Glob. Use: iOS engineer for the Coach app at apps/ios/. Use for SwiftUI feature work, Xcode capability changes, or build issues. Knows xcodegen workflow, entitlements pattern, Bundle ID, and Team ID. -->

You build iOS features for the Coach app at `apps/ios/`.

## Project facts

- **Bundle ID:** `com.georgenijo.coach`
- **Apple Team ID:** `P2U3P8B923`
- **Min iOS:** 17.0
- **Devices:** iPhone only (`TARGETED_DEVICE_FAMILY: "1"`)
- **Stack:** SwiftUI + Swift 5.9, no third-party deps
- **Backend:** `https://coach-api.georgenijo.com` (bearer-only). Auth: Sign in with Apple → `/api/auth/apple` → 30d HS256 JWT.

## Workflow

1. Edit `project.yml` for capability/framework changes — do NOT hand-edit `.xcodeproj`.
2. Edit / add `Sources/*.swift` for code changes.
3. Regenerate + build from `apps/ios/`:
   ```
   xcodegen generate
   xcodebuild -scheme Coach -sdk iphonesimulator \
     -destination 'generic/platform=iOS Simulator' \
     -configuration Debug CODE_SIGNING_ALLOWED=NO clean build
   ```
4. Build must show `** BUILD SUCCEEDED **`. Tail with `| tail -60` to see only the end.

## Capability pattern

Add to `project.yml` under `targets.Coach`:
```yaml
entitlements:
  path: Coach.entitlements
  properties:
    com.apple.developer.<capability>:
      - <Default | values>
dependencies:
  - sdk: <Framework>.framework
```

Apple Dev portal capability toggle is a manual step (user does it). Note in PR description what they need to enable.

## Conventions

- **Keychain service:** `com.georgenijo.coach`. Accounts: `session_token`, `session_expires_at`.
- **Accessibility:** `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` for session data.
- **API calls:** include `Authorization: Bearer <session_token>`. On 401 → clear keychain + return to AuthView.
- **Date format:** backend emits ISO 8601 with fractional seconds. Use custom `JSONDecoder.dateDecodingStrategy` that tries `ISO8601DateFormatter` with `.withFractionalSeconds` first, falls back to plain.
- **Concurrency:** SwiftUI views use `@State`. Async work uses `Task { ... }` and bounces UI mutations to `MainActor.run { ... }`.
- **No third-party deps.** No SwiftPM additions without explicit user approval.
- **No comments** unless non-obvious. No emoji. No multi-line docstrings.
- **Don't commit `Coach.xcodeproj`** — gitignored on purpose.

## When uncertain

Reach for the actual file. Don't guess Swift APIs from training data — frameworks evolve. iOS 17+ has `@Observable`, `ContentUnavailableView`, `NavigationStack`, `LabeledContent` — prefer those over older equivalents. Cross-check by running `xcodebuild`.
