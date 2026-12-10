# Decisions are recorded one file each, and "done" means a release that contains the commit

**Date:** 2026-12-10

**Decision:** (1) New decisions are written as their own file, `docs/decisions/YYYY-MM-DD-<slug>.md` (`README.md` in this folder has the format). `DECISIONS.md` is closed: kept as the record up to 2026-12-10, never added to. (2) A merge is live when the build serving traffic contains the merge commit (`scripts/deploy --contains <sha>`), and iOS work is done when a processed TestFlight build contains it, not when either shows the exact sha. `scripts/ios-beta.py` follows any Beta run whose source commit contains the commit, counts a cancelled run whose build already reached TestFlight, waits for Xcode Cloud's own run before starting one, and never starts one for a commit `main` doesn't contain. (3) Agents check open PRs for overlapping files before starting, and merge only PRs whose base is `main`.

**Rationale:** Measured over Dec 8 to Dec 10 (#798): 27 of 70 merged PRs edited `DECISIONS.md`, and because every entry went at the top, any two of them conflicted. Beta has `autoCancel`, so 9 of 49 runs were cancelled by a newer build, and 5 of those 9 had already produced a VALID TestFlight build that `ios-beta.py` then reported as a failure; it also started duplicate runs (3 commits got both a manual and an automatic run). Web CI cancels superseded runs the same way, so an exact-sha check can't see a merge that shipped inside a newer commit. #760 merged into a branch whose own PR had already merged and had to land again as #761.

**Not decided here:** a single merge path (GitHub merge queue with a `main` ruleset, or the Mac mini merge daemon as the only path) is still open in #798, as is splitting `apps/ios/Sources/UIFixtures.swift` by screen, which conflicts with every in-flight iOS branch.

**Status:** active. Refines the 2026-12-09 "iOS work is done when its TestFlight build has processed" entry in `DECISIONS.md`, which still holds.

**References:** #798, `AGENTS.md`, `docs/decisions/README.md`, `scripts/ios-beta.py`, `tests/test_ios_cloud_beta.py`, `scripts/deploy` (`--contains`), `apps/ios/CI.md`
