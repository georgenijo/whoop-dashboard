"""Offline checks for scripts/ios-beta.py: which run proves a commit, and when it is done."""

import importlib.util
import io
import itertools
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import URLError

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("ios_beta", ROOT / "scripts/ios-beta.py")
beta = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(beta)

# main's history, oldest first. The commit under test is abc1234.
HISTORY = ["aaa0000ff", "abc1234ff", "bbb2222ff", "ccc3333ff"]


def position(sha):
    return next(i for i, commit in enumerate(HISTORY) if commit.startswith(sha))


def run(number, sha, progress="COMPLETE", status="SUCCEEDED"):
    commit = {"commitSha": sha} if sha else None
    return {"id": f"run-{number}", "attributes": {
        "number": number, "executionProgress": progress, "completionStatus": status,
        "sourceCommit": commit}}


def state(progress="COMPLETE", status="SUCCEEDED", sha="abc1234ff"):
    return {"executionProgress": progress, "completionStatus": status, "sourceCommit": {"commitSha": sha}}


def valid(version):
    return [{"version": version, "processingState": "VALID"}]


class FakeAPI:
    """Serves scripted run lists, per-run states and builds; records starts.

    `listings` is a sequence of Beta run lists: each listing call takes the next
    one and the last repeats. `states` and `builds` map a run id to a sequence."""

    def __init__(self, listings, states=None, builds=None, started_run=None):
        self.listings = [list(listing) for listing in listings] or [[]]
        self.states = {k: list(v) for k, v in (states or {}).items()}
        self.builds = {k: list(v) for k, v in (builds or {}).items()}
        self.started_run = started_run or run(999, None, progress="PENDING", status=None)
        self.started = []
        self.followed = []

    def request(self, method, path, body=None):
        if method == "POST":
            self.started.append(body)
            return {"data": self.started_run}
        if "/gitReferences" in path:
            return {"data": [{"id": "ref-main", "attributes": {"canonicalName": "refs/heads/main"}}]}
        if "/buildRuns?" in path:
            return {"data": self.listings.pop(0) if len(self.listings) > 1 else self.listings[0]}
        run_id = path.split("/")[3]
        if path.endswith("/builds"):
            queue = self.builds.get(run_id, [])
            return {"data": [{"attributes": b} for b in (queue.pop(0) if len(queue) > 1 else (queue or [[]])[0])]}
        self.followed.append(run_id)
        return {"data": {"attributes": self.states[run_id].pop(0)}}


class BetaTests(unittest.TestCase):
    def setUp(self):
        beta.contains.cache_clear()
        patch.object(beta.time, "sleep", lambda _: None).start()
        patch.object(beta, "log", lambda _: None).start()
        patch.object(beta, "git_contains", lambda head, sha: None).start()
        patch.object(beta, "github_contains", lambda head, sha: position(head) >= position(sha)).start()
        self.main_contains = patch.object(beta, "main_contains", return_value=True).start()
        self.addCleanup(patch.stopall)

    def go(self, api, *args):
        with patch.object(beta.cloud, "API", return_value=api):
            return beta.main(["abc1234", *args])

    def test_existing_run_for_the_commit_is_reused_not_restarted(self):
        api = FakeAPI([[run(12, "bbb2222ff"), run(11, "abc1234ff"), run(10, "aaa0000ff")]],
                      states={"run-11": [state()]}, builds={"run-11": [valid("11")]})
        self.assertEqual(self.go(api), 0)
        self.assertEqual(api.followed, ["run-11"])
        self.assertEqual(api.started, [])

    def test_a_newer_run_that_contains_the_commit_counts(self):
        api = FakeAPI([[run(13, "ccc3333ff"), run(12, "bbb2222ff"), run(10, "aaa0000ff")]],
                      states={"run-12": [state(sha="bbb2222ff")]}, builds={"run-12": [valid("12")]})
        self.assertEqual(self.go(api), 0)
        self.assertEqual(api.followed, ["run-12"])
        self.assertEqual(api.started, [])

    def test_a_run_cancelled_after_its_build_shipped_is_done(self):
        api = FakeAPI([[run(12, "abc1234ff", status="CANCELED")]],
                      states={"run-12": [state(status="CANCELED")]}, builds={"run-12": [valid("12")]})
        self.assertEqual(self.go(api), 0)
        self.assertEqual(api.started, [])

    def test_a_cancelled_run_whose_build_is_processing_is_waited_for(self):
        processing = [{"version": "12", "processingState": "PROCESSING"}]
        api = FakeAPI([[run(12, "abc1234ff", status="CANCELED")]],
                      states={"run-12": [state(status="CANCELED")] * 2},
                      builds={"run-12": [processing, valid("12")]})
        self.assertEqual(self.go(api), 0)
        self.assertEqual(api.followed, ["run-12", "run-12"])

    def test_a_run_cancelled_before_any_build_hands_over_to_the_newer_run(self):
        api = FakeAPI([[run(12, "abc1234ff", status="CANCELED")],
                       [run(13, "ccc3333ff", progress="RUNNING", status=None),
                        run(12, "abc1234ff", status="CANCELED")]],
                      states={"run-12": [state(status="CANCELED")],
                              "run-13": [state(progress="RUNNING", status=None, sha="ccc3333ff"),
                                         state(sha="ccc3333ff")]},
                      builds={"run-13": [valid("13")]})
        self.assertEqual(self.go(api), 0)
        self.assertEqual(api.followed, ["run-12", "run-13", "run-13"])
        self.assertEqual(api.started, [])

    def test_waits_for_xcode_clouds_own_run_before_starting_one(self):
        api = FakeAPI([[run(10, "aaa0000ff")], [run(10, "aaa0000ff")],
                       [run(11, "abc1234ff", progress="RUNNING", status=None), run(10, "aaa0000ff")]],
                      states={"run-11": [state()]}, builds={"run-11": [valid("11")]})
        self.assertEqual(self.go(api), 0)
        self.assertEqual(api.started, [])

    def test_an_unfinished_run_with_no_commit_yet_is_waited_on_not_duplicated(self):
        api = FakeAPI([[run(11, None, progress="PENDING", status=None), run(10, "aaa0000ff")],
                       [run(11, "abc1234ff", progress="RUNNING", status=None), run(10, "aaa0000ff")]],
                      states={"run-11": [state()]}, builds={"run-11": [valid("11")]})
        self.assertEqual(self.go(api, "--grace", "0"), 0)
        self.assertEqual(api.started, [])

    def test_no_run_after_the_grace_period_starts_beta_on_main(self):
        # The started run is followed by id: the listing may not show it yet.
        api = FakeAPI([[run(10, "aaa0000ff")]],
                      states={"run-13": [state(progress="PENDING", status=None, sha=""),
                                         state(sha="ccc3333ff")]},
                      builds={"run-13": [valid("13")]},
                      started_run=run(13, None, progress="PENDING", status=None))
        self.assertEqual(self.go(api, "--grace", "0"), 0)
        rel = api.started[0]["data"]["relationships"]
        self.assertEqual(rel["workflow"]["data"]["id"], beta.WORKFLOW)
        self.assertEqual(rel["sourceBranchOrTag"]["data"]["id"], "ref-main")
        self.assertEqual(api.followed, ["run-13", "run-13"])

    def test_never_starts_a_run_for_a_commit_main_does_not_contain(self):
        self.main_contains.return_value = False
        api = FakeAPI([[run(10, "aaa0000ff")]])
        self.assertEqual(self.go(api, "--grace", "0"), 1)
        self.assertEqual(api.started, [])

    def test_no_start_reports_a_missing_run_as_not_done(self):
        api = FakeAPI([[]])
        self.assertEqual(self.go(api, "--no-start", "--grace", "0"), 1)
        self.assertEqual(api.started, [])

    def test_archive_alone_is_not_done_until_testflight_processes_it(self):
        api = FakeAPI([[run(11, "abc1234ff")]], states={"run-11": [state()] * 3},
                      builds={"run-11": [[], [{"version": "11", "processingState": "PROCESSING"}], valid("11")]})
        self.assertEqual(self.go(api), 0)
        self.assertEqual(len(api.followed), 3)

    def test_failed_run_or_failed_processing_is_a_failure(self):
        for st, builds in [(state(status="FAILED"), [[]]),
                           (state(), [[{"version": "11", "processingState": "INVALID"}]])]:
            api = FakeAPI([[run(11, "abc1234ff")]], states={"run-11": [st]}, builds={"run-11": builds})
            self.assertEqual(self.go(api), 1)

    def test_running_past_the_timeout_is_a_failure(self):
        api = FakeAPI([[run(11, "abc1234ff")]], states={"run-11": [state(progress="RUNNING")] * 50})
        clock = itertools.chain([0, 0, 0], itertools.repeat(10_000))
        with patch.object(beta.time, "monotonic", side_effect=lambda: next(clock)):
            self.assertEqual(self.go(api, "--timeout", "60"), 1)


class ContainmentTests(unittest.TestCase):
    def setUp(self):
        beta.contains.cache_clear()
        self.addCleanup(beta.contains.cache_clear)

    def test_git_answers_from_a_checkout_that_has_both_commits(self):
        with tempfile.TemporaryDirectory() as tmp:
            def git(*args):
                return subprocess.run(["git", "-C", tmp, *args], check=True, capture_output=True,
                                      text=True).stdout.strip()
            git("init", "-q")
            for message in ("one", "two"):
                git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", message)
            old, new = git("rev-parse", "HEAD~1"), git("rev-parse", "HEAD")
            with patch.object(beta, "ROOT", Path(tmp)):
                self.assertIs(beta.git_contains(new, old), True)
                self.assertIs(beta.git_contains(old, new), False)
                self.assertIsNone(beta.git_contains(new, "f" * 40))  # unknown here: ask GitHub

    def test_a_copy_without_git_falls_back_to_github(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(beta, "ROOT", Path(tmp)), \
             patch.object(beta, "github_contains", return_value=True) as github:
            self.assertTrue(beta.contains("bbb2222ff", "abc1234"))
        github.assert_called_once_with("bbb2222ff", "abc1234")

    def test_github_compare_status_decides(self):
        def answer(status):
            return patch.object(beta, "urlopen", return_value=io.BytesIO(json.dumps({"status": status}).encode()))
        for status, expected in [("ahead", True), ("identical", True), ("behind", False), ("diverged", False)]:
            with answer(status):
                self.assertIs(beta.github_contains("bbb2222", "abc1234"), expected)
        with patch.object(beta, "urlopen", side_effect=URLError("offline")):
            with self.assertRaises(beta.cloud.CloudError):
                beta.github_contains("bbb2222", "abc1234")


if __name__ == "__main__":
    unittest.main()
