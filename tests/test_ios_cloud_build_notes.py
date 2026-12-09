"""The "What's new" notes generator run by the Beta archive's Cloud hook."""

import importlib.util
import io
import json
import os
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "apps/ios/ci_scripts/build_notes.py"
SPEC = importlib.util.spec_from_file_location("build_notes", SCRIPT)
build_notes = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(build_notes)

GIT_ENV = {
    "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.com",
    "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.com",
    "GIT_CONFIG_NOSYSTEM": "1", "HOME": tempfile.gettempdir(),
}


def make_repo(directory, subjects):
    """A repo with one commit per (subject, path), oldest first."""
    env = {**os.environ, **GIT_ENV}
    run = lambda *args: subprocess.run(["git", "-C", str(directory), *args], check=True,
                                       capture_output=True, text=True, env=env)
    run("init", "-q", "-b", "main")
    for index, (subject, path) in enumerate(subjects):
        target = Path(directory) / path / ("f%d" % index)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(subject)
        run("add", "-A")
        run("commit", "-q", "-m", subject)
    return run


def commit(subject, sha="0" * 40):
    return {"sha": sha, "subject": subject, "date": "2026-12-09T10:00:00-05:00"}


class CleanTests(unittest.TestCase):
    def test_conventional_prefix_and_pr_number_are_dropped(self):
        self.assertEqual(build_notes.clean("fix(coach): clearer send errors, failed-turn Retry (#740)"),
                         "Clearer send errors, failed-turn Retry")
        self.assertEqual(build_notes.clean("feat(ios): add Coach Lab side-by-side test app target (#739)"),
                         "Add Coach Lab side-by-side test app target")
        self.assertEqual(build_notes.clean("perf: faster Today"), "Faster Today")
        self.assertEqual(build_notes.clean("feat(ios)!: new sign-in"), "New sign-in")

    def test_housekeeping_types_merges_and_reverts_are_skipped(self):
        for subject in ["chore(ios): iOS work is done when its TestFlight build has processed (#754)",
                        "docs: notes", "test(ios): turn the check list into XCUITests (#735)",
                        "tests: more", "ci: pin", "build(ios): flags", "style: format",
                        "refactor(ios): split views", "Merge pull request #701 from georgenijo/combine",
                        'Revert "fix(ios): animate the scrub guide with its dot"', "", "   "]:
            self.assertIsNone(build_notes.clean(subject), subject)

    def test_plain_subjects_are_kept_and_capitalized_unless_already_cased(self):
        self.assertEqual(build_notes.clean("Start the iOS scrub line at the selected dot (#731)"),
                         "Start the iOS scrub line at the selected dot")
        self.assertEqual(build_notes.clean("iOS: grouped Settings, one model sheet"),
                         "iOS: grouped Settings, one model sheet")
        self.assertEqual(build_notes.clean("fix(ios): iPhone Duo cover display"), "iPhone Duo cover display")
        self.assertEqual(build_notes.clean("Activity: roomier phone layout (#744)"),
                         "Activity: roomier phone layout")
        self.assertEqual(build_notes.clean("fix(ios): don't log HealthKit reads"), "Don't log HealthKit reads")
        # Only a lowercase type counts as a prefix.
        self.assertEqual(build_notes.clean("Fix: something"), "Fix: something")


class SelectTests(unittest.TestCase):
    def test_a_revert_hides_itself_and_the_change_it_backed_out(self):
        changes = build_notes.select([
            commit('Revert "fix(ios): animate the scrub guide with its dot"', "c" * 40),
            commit("fix(ios): animate the scrub guide with its dot", "b" * 40),
            commit("feat(ios): scrub the landform (#728)", "a" * 40),
        ])
        self.assertEqual([c["title"] for c in changes], ["Scrub the landform"])
        self.assertEqual(changes[0]["sha"], "a" * 40)

    def test_keeps_the_newest_up_to_the_limit_in_order(self):
        commits = [commit("fix(ios): change %d" % n, "%040d" % n) for n in range(10, 0, -1)]
        commits.insert(2, commit("chore: skip me"))
        changes = build_notes.select(commits, limit=4)
        self.assertEqual([c["title"] for c in changes], ["Change 10", "Change 9", "Change 8", "Change 7"])
        self.assertEqual(set(changes[0]), {"sha", "title", "date"})


class GeneratorTests(unittest.TestCase):
    def run_main(self, *args):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = build_notes.main(list(args))
        return code, out.getvalue(), err.getvalue()

    def test_reads_first_parent_ios_history_of_head(self):
        with tempfile.TemporaryDirectory() as directory:
            run = make_repo(directory, [
                ("feat(ios): first screen (#1)", "apps/ios"),
                ("feat(web): a web page (#2)", "apps/web"),
                ("docs(ios): readme", "apps/ios"),
                ("fix(ios): second screen (#3)", "apps/ios"),
            ])
            head = run("rev-parse", "HEAD").stdout.strip()
            out = Path(directory) / "apps/ios/BuildNotes.json"
            code, stdout, _ = self.run_main("--repo", directory, "--out", str(out), "--build", "265")
            self.assertEqual(code, 0)
            self.assertIn("2 changes for build 265", stdout)
            notes = json.loads(out.read_text())
            self.assertEqual(notes["build"], "265")
            self.assertEqual(notes["commit"], head)
            self.assertEqual([c["title"] for c in notes["changes"]], ["Second screen", "First screen"])
            self.assertEqual(notes["changes"][0]["sha"], head)
            self.assertRegex(notes["changes"][0]["date"], r"^\d{4}-\d\d-\d\dT")
            self.assertEqual(out.stat().st_mode & 0o777, 0o644)

    def test_a_shallow_clone_is_deepened_for_older_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            origin = Path(directory) / "origin"
            origin.mkdir()
            make_repo(origin, [("fix(ios): change %d" % n, "apps/ios") for n in range(1, 6)])
            clone = Path(directory) / "clone"
            subprocess.run(["git", "clone", "-q", "--depth", "1", origin.as_uri(), str(clone)],
                           check=True, capture_output=True, env={**os.environ, **GIT_ENV})
            out = Path(directory) / "notes.json"
            code, _, err = self.run_main("--repo", str(clone), "--out", str(out))
            self.assertEqual(code, 0, err)
            self.assertEqual(len(json.loads(out.read_text())["changes"]), 5)

    def test_failure_writes_nothing_and_says_so_in_one_line(self):
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory) / "BuildNotes.json"
            code, _, err = self.run_main("--repo", directory, "--out", str(out))
            self.assertEqual(code, 1)
            self.assertFalse(out.exists())
            self.assertEqual(len(err.strip().splitlines()), 1)
            self.assertTrue(err.startswith("Build notes skipped:"))
            self.assertEqual(os.listdir(directory), [])

    def test_no_user_facing_changes_writes_nothing(self):
        with tempfile.TemporaryDirectory() as directory:
            make_repo(directory, [("chore(ios): bump", "apps/ios"), ("feat(web): page", "apps/web")])
            out = Path(directory) / "BuildNotes.json"
            code, _, err = self.run_main("--repo", directory, "--out", str(out))
            self.assertEqual(code, 1)
            self.assertFalse(out.exists())
            self.assertIn("no user-facing changes", err)


if __name__ == "__main__":
    unittest.main()
