"""Offline checks for scripts/ios-beta.py: which run proves a commit, and when it is done."""

import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("ios_beta", ROOT / "scripts/ios-beta.py")
beta = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(beta)


def run(number, sha, progress="COMPLETE", status="SUCCEEDED"):
    return {"id": f"run-{number}", "attributes": {
        "number": number, "executionProgress": progress, "completionStatus": status,
        "sourceCommit": {"commitSha": sha}}}


class FakeAPI:
    """Serves a scripted sequence of run states and builds; records starts."""

    def __init__(self, runs, states=(), builds=(), refs=None):
        self.runs, self.states, self.builds = list(runs), list(states), list(builds)
        self.refs = refs or [{"id": "ref-main", "attributes": {"canonicalName": "refs/heads/main"}}]
        self.started = []

    def request(self, method, path, body=None):
        if method == "POST":
            self.started.append(body)
            return {"data": run(999, "", progress="PENDING", status=None)}
        if "/gitReferences" in path:
            return {"data": self.refs}
        if path.endswith("/builds"):
            return {"data": [{"attributes": b} for b in (self.builds.pop(0) if self.builds else [])]}
        if "/buildRuns?" in path:
            return {"data": self.runs}
        return {"data": {"attributes": self.states.pop(0)}}


def done(progress="COMPLETE", status="SUCCEEDED"):
    return {"executionProgress": progress, "completionStatus": status, "sourceCommit": {"commitSha": "abc1234ff"}}


class BetaTests(unittest.TestCase):
    def setUp(self):
        patch.object(beta.time, "sleep", lambda _: None).start()
        patch.object(beta, "log", lambda _: None).start()
        self.addCleanup(patch.stopall)

    def test_existing_run_for_the_commit_is_reused_not_restarted(self):
        api = FakeAPI([run(12, "fffffff"), run(11, "abc1234ff")], states=[done()],
                      builds=[[{"version": "11", "processingState": "VALID"}]])
        with patch.object(beta.cloud, "API", return_value=api):
            self.assertEqual(beta.main(["abc1234"]), 0)
        self.assertEqual(api.started, [])

    def test_missing_run_starts_beta_on_main(self):
        api = FakeAPI([run(12, "fffffff")], states=[done()],
                      builds=[[{"version": "13", "processingState": "VALID"}]])
        with patch.object(beta.cloud, "API", return_value=api):
            self.assertEqual(beta.main(["abc1234"]), 0)
        rel = api.started[0]["data"]["relationships"]
        self.assertEqual(rel["workflow"]["data"]["id"], beta.WORKFLOW)
        self.assertEqual(rel["sourceBranchOrTag"]["data"]["id"], "ref-main")

    def test_no_start_reports_a_missing_run_as_not_done(self):
        api = FakeAPI([])
        with patch.object(beta.cloud, "API", return_value=api):
            self.assertEqual(beta.main(["abc1234", "--no-start"]), 1)
        self.assertEqual(api.started, [])

    def test_archive_alone_is_not_done_until_testflight_processes_it(self):
        api = FakeAPI([run(11, "abc1234ff")], states=[done(), done(), done()],
                      builds=[[], [{"version": "11", "processingState": "PROCESSING"}],
                              [{"version": "11", "processingState": "VALID"}]])
        with patch.object(beta.cloud, "API", return_value=api):
            self.assertEqual(beta.main(["abc1234"]), 0)
        self.assertEqual(api.builds, [])

    def test_failed_run_or_failed_processing_is_a_failure(self):
        for state, builds in [(done(status="FAILED"), []),
                              (done(), [[{"version": "11", "processingState": "INVALID"}]])]:
            api = FakeAPI([run(11, "abc1234ff")], states=[state], builds=builds)
            with patch.object(beta.cloud, "API", return_value=api):
                self.assertEqual(beta.main(["abc1234"]), 1)

    def test_running_past_the_timeout_is_a_failure(self):
        api = FakeAPI([run(11, "abc1234ff")], states=[done(progress="RUNNING")] * 50)
        with patch.object(beta.cloud, "API", return_value=api), \
             patch.object(beta.time, "monotonic", side_effect=[0, 0, 10_000]):
            self.assertEqual(beta.main(["abc1234", "--timeout", "60"]), 1)


if __name__ == "__main__":
    unittest.main()
