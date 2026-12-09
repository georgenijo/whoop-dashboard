"""Pull-based auto-deployer (scripts/auto-deploy, issue #763).

Runs the real script against a throwaway git remote + clone, with fake `gh`
(CI state, issue creation) and `curl` (/api/health) on PATH, and a fake
scripts/deploy committed into the throwaway repo. Nothing here talks to
GitHub, Fleet or opti.
"""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
AUTO_DEPLOY = ROOT / "scripts/auto-deploy"
BASH = shutil.which("bash")

FAKE_GH = r"""#!/usr/bin/env bash
case "$1" in
  api)
    echo "$*" >> "$FAKE_DIR/gh-api.log"
    cat "$FAKE_DIR/ci" 2>/dev/null || echo none
    ;;
  issue)
    printf '%s\n' "$@" > "$FAKE_DIR/issue"
    ;;
esac
"""

FAKE_CURL = r"""#!/usr/bin/env bash
s=$(cat "$FAKE_DIR/serving" 2>/dev/null)
[ -n "$s" ] || exit 7
printf '{"status":"ok","sha":"%s","built_at":"x","uptime_s":1}' "$s"
"""

# Stand-in for scripts/deploy, committed into the throwaway repo so the
# default path (extract scripts/deploy at the target sha) is what runs.
FAKE_DEPLOY = r"""#!/usr/bin/env bash
echo "$@" >> "$FAKE_DIR/deploy-calls"
echo "deploy version: VERSION_MARKER"
if [ -n "$FAKE_DEPLOY_OUTPUT" ]; then echo "$FAKE_DEPLOY_OUTPUT"; fi
exit "${FAKE_DEPLOY_RC:-0}"
"""


def git(cwd, *args):
    return subprocess.run(["git", "-C", str(cwd), *args], check=True,
                          capture_output=True, text=True).stdout.strip()


class AutoDeployTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.fake = self.tmp / "fake"
        bindir = self.fake / "bin"
        bindir.mkdir(parents=True)
        for name, body in (("gh", FAKE_GH), ("curl", FAKE_CURL)):
            p = bindir / name
            p.write_text(body)
            p.chmod(0o755)

        # "GitHub": a bare repo. "opti's checkout": a clone of it.
        self.remote = self.tmp / "remote.git"
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(self.remote)], check=True)
        self.work = self.tmp / "work"
        subprocess.run(["git", "clone", "-q", str(self.remote), str(self.work)],
                       check=True, capture_output=True)
        git(self.work, "config", "user.email", "t@example.com")
        git(self.work, "config", "user.name", "t")
        self.sha1 = self.commit("v1")
        self.app = self.tmp / "app"
        subprocess.run(["git", "clone", "-q", str(self.remote), str(self.app)],
                       check=True, capture_output=True)
        self.state = self.tmp / "state"

        self.env = dict(os.environ)
        self.env.update({
            "PATH": f"{bindir}:{self.env['PATH']}",
            "FAKE_DIR": str(self.fake),
            "AUTO_DEPLOY_STATE_DIR": str(self.state),
            "AUTO_DEPLOY_APP_ROOT": str(self.app),
            "AUTO_DEPLOY_REPO_URL": str(self.remote),
            "AUTO_DEPLOY_LOCK_DIR": str(self.tmp / "deploy.lock"),
        })

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    # --- helpers -----------------------------------------------------------
    def commit(self, marker):
        d = self.work / "scripts"
        d.mkdir(exist_ok=True)
        (d / "deploy").write_text(FAKE_DEPLOY.replace("VERSION_MARKER", marker))
        git(self.work, "add", "-A")
        git(self.work, "commit", "-q", "-m", marker)
        git(self.work, "push", "-q", "origin", "HEAD:main")
        return git(self.work, "rev-parse", "HEAD")

    def set_ci(self, state):
        (self.fake / "ci").write_text(state + "\n")

    def set_serving(self, sha):
        (self.fake / "serving").write_text(sha[:7] if sha else "")

    def run_tick(self, *args, **extra_env):
        env = dict(self.env, **extra_env)
        return subprocess.run([BASH, str(AUTO_DEPLOY), *args], env=env,
                              capture_output=True, text=True)

    def deploy_calls(self):
        p = self.fake / "deploy-calls"
        return p.read_text().splitlines() if p.exists() else []

    def records(self):
        p = self.state / "deploys.jsonl"
        return [json.loads(l) for l in p.read_text().splitlines()] if p.exists() else []

    # --- tests -------------------------------------------------------------
    def test_up_to_date_does_nothing(self):
        self.set_serving(self.sha1)
        self.set_ci("completed/success")
        r = self.run_tick()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("up to date", r.stdout)
        self.assertEqual(self.deploy_calls(), [])

    def test_green_new_sha_deploys_with_that_shas_deploy_script(self):
        self.set_serving(self.sha1)
        sha2 = self.commit("v2")
        self.set_ci("completed/success")
        r = self.run_tick()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self.deploy_calls(), [f"--ref {sha2}"])
        self.assertIn("deploy version: v2", r.stdout)  # scripts/deploy AT sha2
        rec = self.records()
        self.assertEqual(len(rec), 1)
        self.assertEqual(rec[0]["status"], "ok")
        self.assertEqual(rec[0]["sha"], sha2)
        self.assertEqual(rec[0]["from"], self.sha1[:7])

    def test_pending_failed_or_cancelled_ci_is_never_deployed(self):
        self.set_serving(self.sha1)
        self.commit("v2")
        for state in ("in_progress/none", "queued/none", "completed/failure",
                      "completed/cancelled", "none", "unknown(gh api failed)"):
            self.set_ci(state)
            r = self.run_tick()
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("not deployable", r.stdout)
        self.assertEqual(self.deploy_calls(), [])
        self.assertEqual(self.records(), [])

    def test_ci_query_targets_main_and_head_sha(self):
        self.set_serving(self.sha1)
        sha2 = self.commit("v2")
        self.set_ci("in_progress/none")
        self.run_tick()
        call = (self.fake / "gh-api.log").read_text()
        self.assertIn(f"head_sha={sha2}", call)
        self.assertIn("branch=main", call)
        self.assertIn('select(.name == "Web CI")', call)

    def test_failure_is_recorded_notified_and_not_retried(self):
        self.set_serving(self.sha1)
        sha2 = self.commit("v2")
        self.set_ci("completed/success")
        r = self.run_tick(FAKE_DEPLOY_RC="1",
                          FAKE_DEPLOY_OUTPUT="FAILED: build exited 1 — NOT restarting the service.")
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual((self.state / "failed-sha").read_text().strip(), sha2)
        rec = self.records()[-1]
        self.assertEqual(rec["status"], "error")
        self.assertIn("build exited 1", rec["reason"])
        issue = (self.fake / "issue").read_text()
        self.assertIn(f"Auto-deploy failed: {sha2[:7]}", issue)
        self.assertIn("build exited 1", issue)

        # Next tick: same sha, still green — back off, no second deploy.
        r = self.run_tick(FAKE_DEPLOY_RC="1")
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn("already failed", r.stdout)
        self.assertEqual(len(self.deploy_calls()), 1)

        # A new sha lands and goes green: it deploys, and clears the marker.
        sha3 = self.commit("v3")
        r = self.run_tick()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self.deploy_calls()[-1], f"--ref {sha3}")
        self.assertFalse((self.state / "failed-sha").exists())

    def test_two_quick_merges_deploy_only_the_newest(self):
        self.set_serving(self.sha1)
        self.commit("v2")
        sha3 = self.commit("v3")
        self.set_ci("completed/success")
        self.run_tick()
        self.assertEqual(self.deploy_calls(), [f"--ref {sha3}"])

    def test_kill_switch(self):
        self.set_serving(self.sha1)
        self.commit("v2")
        self.set_ci("completed/success")
        self.state.mkdir(parents=True, exist_ok=True)
        (self.state / "paused").touch()
        r = self.run_tick()
        self.assertEqual(r.returncode, 0)
        self.assertIn("paused", r.stdout)
        self.assertEqual(self.deploy_calls(), [])
        self.assertFalse((self.fake / "gh-api.log").exists())

    def test_held_lock_skips_tick(self):
        self.set_serving(self.sha1)
        self.commit("v2")
        self.set_ci("completed/success")
        (self.tmp / "deploy.lock").mkdir()  # no readable pid: treated as held
        r = self.run_tick()
        self.assertEqual(r.returncode, 0)
        self.assertIn("holds", r.stdout)
        self.assertEqual(self.deploy_calls(), [])

    def test_losing_lock_race_is_not_a_failure(self):
        self.set_serving(self.sha1)
        self.commit("v2")
        self.set_ci("completed/success")
        r = self.run_tick(FAKE_DEPLOY_RC="1",
                          FAKE_DEPLOY_OUTPUT="FAILED: another deploy is already running on opti")
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertFalse((self.state / "failed-sha").exists())
        self.assertFalse((self.fake / "issue").exists())
        self.assertEqual(self.records()[-1]["status"], "skipped_locked")

    def test_service_down_still_deploys_green_head(self):
        self.set_serving("")
        sha2 = self.commit("v2")
        self.set_ci("completed/success")
        r = self.run_tick()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self.deploy_calls(), [f"--ref {sha2}"])

    def test_manual_rollback_is_not_undone(self):
        self.set_serving(self.sha1)
        sha2 = self.commit("v2")
        self.set_ci("completed/success")
        self.run_tick()
        self.assertEqual(self.deploy_calls(), [f"--ref {sha2}"])
        self.set_serving(sha2)
        self.run_tick()  # up to date

        # Operator rolls prod back to sha1. HEAD is still sha2, still green.
        self.set_serving(self.sha1)
        r = self.run_tick()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("deliberate rollback", r.stdout)
        self.assertEqual(len(self.deploy_calls()), 1)

        # The next merge deploys normally.
        sha3 = self.commit("v3")
        self.run_tick()
        self.assertEqual(self.deploy_calls()[-1], f"--ref {sha3}")

    def test_manual_deploy_of_head_counts_as_handled(self):
        sha2 = self.commit("v2")
        self.set_ci("completed/success")
        self.set_serving(sha2)  # someone ran scripts/deploy by hand
        self.run_tick()
        self.set_serving(self.sha1)  # then rolled back
        self.run_tick()
        self.assertEqual(self.deploy_calls(), [])

    def test_status_changes_nothing(self):
        self.set_serving(self.sha1)
        self.commit("v2")
        self.set_ci("completed/success")
        r = self.run_tick("--status")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("ci:", r.stdout)
        self.assertEqual(self.deploy_calls(), [])


if __name__ == "__main__":
    unittest.main()
