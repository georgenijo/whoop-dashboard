# Allow the microphone on the app's own pages, for on-device dictation only

**Date:** 2026-12-10

**Decision:** The `Permissions-Policy` header changes from `microphone=()` to `microphone=(self)`, so Coach's composer can dictate on the web as the iOS app does. Dictation uses the Web Speech API with `processLocally = true` and is offered only where the browser reports on-device recognition for the reader's language (`SpeechRecognition.available({ langs, processLocally: true })`). Where the browser would have to send audio to a speech service (no `processLocally`, as in Safari and Firefox today), no microphone is shown. Every other feature in the policy stays denied.

**Rationale:** The iOS app transcribes on the phone, and what someone says to a health coach should not reach a third-party speech service as a side effect of a convenience. `(self)` grants the microphone to this origin's own documents only. Embedded third-party frames get nothing, and the app already refuses to be framed (`frame-ancestors 'none'`, `X-Frame-Options: DENY`). The browser still asks the reader before any page can use the microphone. The cost is reach: only browsers with on-device recognition get dictation.

**Status:** active

**References:** `apps/web/src/lib/security-headers.ts`, `apps/web/src/components/coach/useDictation.ts`, `apps/ios/Sources/Dictation/`, the security-headers entry in `DECISIONS.md`
