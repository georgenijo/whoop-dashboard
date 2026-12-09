"""Exercise the Cloud hook without installing tools or invoking Xcode."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
HOOK = ROOT / "apps/ios/ci_scripts/ci_post_clone.sh"
NOTES = ROOT / "apps/ios/ci_scripts/build_notes.py"
GIT_ENV = {
    "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.com",
    "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.com",
}


class CloudHookTests(unittest.TestCase):
    def run_hook(self, actual_build, installed=True, ci_env=None, repo=False, notes_script=True):
        """Runs the hook in a fake checkout; returns (result, calls, BuildNotes.json or None)."""
        expected = json.loads((ROOT / "apps/ios/ci/workflows.json").read_text())["xcode"]["version"]
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            tools = base / "bin"
            tools.mkdir()
            (base / "apps/ios/Resources").mkdir(parents=True)
            if notes_script:
                (base / "apps/ios/ci_scripts").mkdir()
                shutil.copy(NOTES, base / "apps/ios/ci_scripts/build_notes.py")
            if repo:
                git_env = {**os.environ, **GIT_ENV}
                for args in (["init", "-q", "-b", "main"], ["add", "-A"],
                             ["commit", "-q", "-m", "fix(ios): what's new sheet (#1)"]):
                    subprocess.run(["git", "-C", str(base), *args], check=True, capture_output=True, env=git_env)
            log = base / "calls"
            notes = base / "apps/ios/Resources/BuildNotes.json"

            def tool(name, body):
                path = tools / name
                path.write_text("#!/bin/sh\n" + body + "\n")
                path.chmod(0o755)

            tool("plutil", f"echo '{expected}'")
            tool("xcodebuild", f"printf 'Xcode 27.2\\nBuild version {actual_build}\\n'")
            tool("brew", 'echo brew >> "$HOOK_LOG"\nexit 9')
            if installed:
                tool("xcodegen", 'echo "xcodegen:$*:$PWD" >> "$HOOK_LOG"')
            env = {key: value for key, value in os.environ.items() if not key.startswith("CI_")}
            env.update({"PATH": f"{tools}:/usr/bin:/bin",
                        "CI_PRIMARY_REPOSITORY_PATH": str(base), "HOOK_LOG": str(log), **(ci_env or {})})
            result = subprocess.run(["/bin/sh", str(HOOK)], env=env, capture_output=True, text=True)
            written = json.loads(notes.read_text()) if notes.exists() else None
            leftovers = [p.name for p in notes.parent.iterdir() if p.name.startswith(".BuildNotes")]
            self.assertEqual(leftovers, [])
            return result, log.read_text() if log.exists() else "", written

    def test_wrong_xcode_stops_before_generation_or_install(self):
        result, calls, _ = self.run_hook("retired-build")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Xcode build mismatch", result.stderr)
        self.assertEqual(calls, "")

    def test_matching_xcode_generates_in_app_directory(self):
        expected = json.loads((ROOT / "apps/ios/ci/workflows.json").read_text())["xcode"]["version"]
        result, calls, _ = self.run_hook(expected)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("xcodegen:generate:", calls)
        self.assertTrue(calls.strip().endswith("/apps/ios"))
        self.assertNotIn("brew", calls)

    def test_install_failure_stops_build(self):
        expected = json.loads((ROOT / "apps/ios/ci/workflows.json").read_text())["xcode"]["version"]
        result, calls, _ = self.run_hook(expected, installed=False)
        self.assertEqual(result.returncode, 9)
        self.assertEqual(calls, "brew\n")

    # MARK: What's new notes

    def expected_build(self):
        return json.loads((ROOT / "apps/ios/ci/workflows.json").read_text())["xcode"]["version"]

    def test_beta_archive_writes_build_notes_before_generating(self):
        result, calls, notes = self.run_hook(
            self.expected_build(), repo=True,
            ci_env={"CI_WORKFLOW": "Beta", "CI_XCODEBUILD_ACTION": "archive", "CI_BUILD_NUMBER": "265"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("xcodegen:generate:", calls)
        self.assertEqual(notes["build"], "265")
        self.assertEqual([c["title"] for c in notes["changes"]], ["What's new sheet"])

    def test_beta_without_an_action_variable_still_writes_notes(self):
        _, _, notes = self.run_hook(self.expected_build(), repo=True,
                                    ci_env={"CI_WORKFLOW": "Beta", "CI_BUILD_NUMBER": "7"})
        self.assertEqual(notes["build"], "7")

    def test_verify_and_other_runs_get_no_notes(self):
        for ci_env in ({"CI_WORKFLOW": "Verify", "CI_XCODEBUILD_ACTION": "test-without-building"},
                       {"CI_WORKFLOW": "Verify"},
                       {"CI_WORKFLOW": "Beta", "CI_XCODEBUILD_ACTION": "build-for-testing"},
                       {}):
            result, calls, notes = self.run_hook(self.expected_build(), repo=True, ci_env=ci_env)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("xcodegen:generate:", calls)
            self.assertIsNone(notes, ci_env)

    def test_a_notes_failure_never_stops_the_build(self):
        beta = {"CI_WORKFLOW": "Beta", "CI_BUILD_NUMBER": "265"}
        # Not a git checkout: the generator fails and says so in one line.
        result, calls, notes = self.run_hook(self.expected_build(), ci_env=beta)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("xcodegen:generate:", calls)
        self.assertIsNone(notes)
        self.assertEqual(result.stderr.strip().splitlines(), [result.stderr.strip()])
        self.assertIn("Build notes skipped", result.stderr)
        # The generator itself missing.
        result, calls, notes = self.run_hook(self.expected_build(), ci_env=beta, notes_script=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("xcodegen:generate:", calls)
        self.assertIsNone(notes)
