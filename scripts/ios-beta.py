#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pyjwt[crypto]"]
# ///
"""Wait for the Xcode Cloud Beta build that contains a main commit, starting one only if none will.

uv run --env-file <credentials.env> scripts/ios-beta.py <commit-sha>

A merged commit often ships inside a newer Beta run than its own: Beta has
autoCancel, so a merge landing minutes after another cancels the earlier run,
and Xcode Cloud starts its own run on push. So this follows any Beta run whose
source commit *contains* <commit-sha> (an exact match, or a descendant):

- It takes the oldest such run among the recent ones. When there is none yet,
  it waits up to --grace seconds for Xcode Cloud's automatic run to appear, and
  only then starts Beta on main, after checking that main contains the commit.
- A run that ends CANCELED is judged by its builds: a VALID build means done, a
  build still processing is waited for, and no build means it was superseded,
  so the newer Beta run that contains the commit is followed instead.

Containment uses `git merge-base --is-ancestor` when run from a git checkout
that has both commits, and GitHub's compare API otherwise (a `git archive` copy
has no .git). Set GITHUB_TOKEN to raise GitHub's unauthenticated rate limit.

Exit 0: a TestFlight build containing the commit has finished processing.
Exit 1: the run or the build failed, or it did not finish in --timeout.
Exit 2: configuration or credential error.

Credentials: ASC_KEY_ID, ASC_ISSUER_ID, optional ASC_KEY_PATH (same as ios-cloud.py).
"""

import argparse
import functools
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[1]
_spec = importlib.util.spec_from_file_location("ios_cloud", ROOT / "scripts/ios-cloud.py")
cloud = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cloud)

MANIFEST = json.loads((ROOT / "apps/ios/ci/workflows.json").read_text())
WORKFLOW = MANIFEST["beta"]["id"]
REPOSITORY = MANIFEST["repository"]["id"]
GITHUB_REPO = MANIFEST["repository"]["httpCloneUrl"].removeprefix("https://github.com/").removesuffix(".git")

# A run that ended CANCELED with no build: a newer run replaced it.
SUPERSEDED = "superseded"


def git_contains(head, sha):
    """True/False from the local checkout, or None when it can't tell (no .git, unknown commit)."""
    if not (ROOT / ".git").exists():
        return None
    result = subprocess.run(["git", "-C", str(ROOT), "merge-base", "--is-ancestor", sha, head],
                            capture_output=True)
    return {0: True, 1: False}.get(result.returncode)


def github_contains(head, sha):
    request = Request(f"https://api.github.com/repos/{GITHUB_REPO}/compare/{sha}...{head}",
                      headers={"Accept": "application/vnd.github+json"})
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token:
        request.add_header("Authorization", f"Bearer {token}")
    try:
        with urlopen(request, timeout=30) as response:
            status = json.load(response)["status"]
    except (HTTPError, URLError, OSError, ValueError, KeyError) as error:
        raise cloud.CloudError(f"GitHub could not compare {sha[:7]} with {head[:7]}: {error}") from error
    return status in ("ahead", "identical")


@functools.cache
def contains(head, sha):
    """Whether commit `head` contains commit `sha` (is it, or descends from it)."""
    if head.startswith(sha):
        return True
    known = git_contains(head, sha)
    return known if known is not None else github_contains(head, sha)


def main_contains(sha):
    """Whether main contains `sha`; assumed yes when GitHub can't say."""
    try:
        return github_contains("main", sha)
    except cloud.CloudError as error:
        log(f"warning: {error}; assuming main contains it")
        return True


def recent_runs(api):
    return api.request("GET", f"/v1/ciWorkflows/{WORKFLOW}/buildRuns?limit=25&sort=-number")["data"]


def find_run(api, sha, after):
    """The oldest recent run numbered above `after` that contains `sha`, and whether any
    unfinished run above `after` has no source commit yet (it may turn out to contain it).

    Beta only builds main, so runs are in commit order: walking from the newest,
    the first run that does not contain `sha` ends the search."""
    found, pending = None, False
    for run in sorted(recent_runs(api), key=lambda r: r["attributes"]["number"], reverse=True):
        attributes = run["attributes"]
        if attributes["number"] <= after:
            break
        commit = (attributes.get("sourceCommit") or {}).get("commitSha")
        if not commit:
            pending = pending or attributes.get("executionProgress") != "COMPLETE"
        elif contains(commit, sha):
            found = run
        else:
            break
    return found, pending


def acquire(api, sha, after, grace, deadline, poll):
    """Wait up to `grace` seconds (and while a run's commit is still unknown) for a containing run."""
    grace_end = time.monotonic() + grace
    told = False
    while True:
        run, pending = find_run(api, sha, after)
        if run or time.monotonic() >= deadline or not (pending or time.monotonic() < grace_end):
            return run
        if not told:
            log(f"no Beta run contains {sha[:7]} yet; waiting for Xcode Cloud to start one")
            told = True
        time.sleep(poll)


def main_tip(api):
    refs = api.request("GET", f"/v1/scmRepositories/{REPOSITORY}/gitReferences?limit=200")["data"]
    for ref in refs:
        if ref["attributes"].get("canonicalName") == "refs/heads/main":
            return ref
    raise cloud.CloudError("main is not a known git reference of the Xcode Cloud repository")


def start(api, ref):
    body = {"data": {"type": "ciBuildRuns", "relationships": {
        "workflow": {"data": {"type": "ciWorkflows", "id": WORKFLOW}},
        "sourceBranchOrTag": {"data": {"type": "scmGitReferences", "id": ref["id"]}}}}}
    return api.request("POST", "/v1/ciBuildRuns", body)["data"]


def run_state(api, run_id):
    return api.request("GET", f"/v1/ciBuildRuns/{run_id}")["data"]["attributes"]


def builds(api, run_id):
    return [b["attributes"] for b in api.request("GET", f"/v1/ciBuildRuns/{run_id}/builds")["data"]]


def log(message):
    print(f"{time.strftime('%H:%M:%S')} {message}", flush=True)


def wait(api, run, deadline, poll):
    """0 when the run's TestFlight build is processed, 1 on failure or timeout,
    SUPERSEDED when the run was cancelled before it produced a build."""
    number = run["attributes"]["number"]
    last = None
    while time.monotonic() < deadline:
        attributes = run_state(api, run["id"])
        progress, status = attributes["executionProgress"], attributes.get("completionStatus")
        if progress != "COMPLETE":
            if progress != last:
                commit = (attributes.get("sourceCommit") or {}).get("commitSha", "")[:7] or "?"
                log(f"run {number} ({commit}): {progress}")
                last = progress
        elif status not in ("SUCCEEDED", "CANCELED"):
            log(f"run {number}: {status}")
            return 1
        else:
            # A cancelled run is judged by what it already uploaded: autoCancel often
            # stops a run after its build reached TestFlight.
            found = builds(api, run["id"])
            states = {b.get("version"): b.get("processingState") for b in found}
            if status == "CANCELED" and not found:
                log(f"run {number}: cancelled before it produced a build")
                return SUPERSEDED
            if found and all(state == "VALID" for state in states.values()):
                note = " (the run was cancelled after its build uploaded)" if status == "CANCELED" else ""
                for version in states:
                    log(f"run {number}: TestFlight build {version} processed{note}")
                return 0
            if any(state in ("FAILED", "INVALID") for state in states.values()):
                log(f"run {number}: build processing {states}")
                return 1
            if states != last:
                log(f"run {number}: archived; TestFlight processing {states or 'not uploaded yet'}")
                last = states
        time.sleep(poll)
    log(f"run {number}: not finished in time")
    return 1


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("sha", help="the merged commit on main (7+ characters)")
    parser.add_argument("--timeout", type=int, default=3600, help="seconds to wait in all (default 3600)")
    parser.add_argument("--poll", type=int, default=30, help="seconds between checks (default 30)")
    parser.add_argument("--grace", type=int, default=180,
                        help="seconds to wait for Xcode Cloud's own run before starting one (default 180)")
    parser.add_argument("--no-start", action="store_true", help="only wait for an existing run")
    args = parser.parse_args(argv)
    if len(args.sha) < 7:
        parser.error("give at least 7 characters of the commit")
    sha = args.sha
    deadline = time.monotonic() + args.timeout
    try:
        api = cloud.API()
        after, started = 0, False
        while True:
            run = acquire(api, sha, after, 0 if started else args.grace, deadline, args.poll)
            if run is None:
                if started:
                    log(f"no Beta run containing {sha[:7]} after run {after}")
                    return 1
                if args.no_start:
                    log(f"no Beta run contains {sha[:7]}")
                    return 1
                if not main_contains(sha):
                    log(f"main does not contain {sha[:7]}; merge it before waiting for its build")
                    return 1
                # Beta builds main's tip, which contains the commit.
                run = start(api, main_tip(api))
                started = True
                log(f"no Beta run contained {sha[:7]}; started run {run['attributes']['number']} on main")
            else:
                commit = (run["attributes"].get("sourceCommit") or {}).get("commitSha", "")
                exact = "" if commit.startswith(sha) else f" (at {commit[:7]}, which contains it)"
                log(f"following run {run['attributes']['number']} for {sha[:7]}{exact}")
            result = wait(api, run, deadline, args.poll)
            if result != SUPERSEDED:
                return result
            after = run["attributes"]["number"]
    except cloud.CloudError as error:
        log(f"error: {error}")
        return 2


if __name__ == "__main__":
    sys.exit(main())
