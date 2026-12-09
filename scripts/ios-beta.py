#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pyjwt[crypto]"]
# ///
"""Start (if needed) and wait for the Xcode Cloud Beta build of a main commit.

uv run --env-file <credentials.env> scripts/ios-beta.py <commit-sha>

Finds the Beta run whose source commit is <commit-sha>. If there is none and
the commit is the tip of main, starts Beta on main (Xcode Cloud does not always
start it on push); main's tip contains the commit once merged. Then waits for the run to finish and for its TestFlight
build to finish processing, and prints the build number.

Exit 0: the build for this commit is processed in TestFlight.
Exit 1: the run or the build failed, or it did not finish in --timeout.
Exit 2: configuration or credential error.

Credentials: ASC_KEY_ID, ASC_ISSUER_ID, optional ASC_KEY_PATH (same as ios-cloud.py).
"""

import argparse
import importlib.util
import json
from pathlib import Path
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
_spec = importlib.util.spec_from_file_location("ios_cloud", ROOT / "scripts/ios-cloud.py")
cloud = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cloud)

MANIFEST = json.loads((ROOT / "apps/ios/ci/workflows.json").read_text())
WORKFLOW = MANIFEST["beta"]["id"]
REPOSITORY = MANIFEST["repository"]["id"]


def runs_for(api, sha):
    data = api.request("GET", f"/v1/ciWorkflows/{WORKFLOW}/buildRuns?limit=25&sort=-number")["data"]
    return [r for r in data if (r["attributes"].get("sourceCommit") or {}).get("commitSha", "").startswith(sha)]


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


def wait(api, run, timeout, poll):
    deadline = time.monotonic() + timeout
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
        elif status != "SUCCEEDED":
            log(f"run {number}: {status}")
            return 1
        else:
            found = builds(api, run["id"])
            states = {b.get("version"): b.get("processingState") for b in found}
            if found and all(state == "VALID" for state in states.values()):
                for version in states:
                    log(f"run {number}: TestFlight build {version} processed")
                return 0
            if any(state in ("FAILED", "INVALID") for state in states.values()):
                log(f"run {number}: build processing {states}")
                return 1
            if states != last:
                log(f"run {number}: archived; TestFlight processing {states or 'not uploaded yet'}")
                last = states
        time.sleep(poll)
    log(f"run {number}: not finished after {timeout}s")
    return 1


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("sha", help="the merged commit on main (7+ characters)")
    parser.add_argument("--timeout", type=int, default=3600, help="seconds to wait (default 3600)")
    parser.add_argument("--poll", type=int, default=30, help="seconds between checks (default 30)")
    parser.add_argument("--no-start", action="store_true", help="only wait for an existing run")
    args = parser.parse_args(argv)
    if len(args.sha) < 7:
        parser.error("give at least 7 characters of the commit")
    try:
        api = cloud.API()
        found = runs_for(api, args.sha)
        if found:
            run = found[0]
            log(f"run {run['attributes']['number']} already exists for {args.sha[:7]}")
        else:
            if args.no_start:
                log(f"no Beta run for {args.sha[:7]}")
                return 1
            ref = main_tip(api)
            run = start(api, ref)
            # Beta builds main's tip, which contains the commit once it is merged.
            log(f"no Beta run for {args.sha[:7]}; started run {run['attributes']['number']} on main")
        return wait(api, run, args.timeout, args.poll)
    except cloud.CloudError as error:
        log(f"error: {error}")
        return 2


if __name__ == "__main__":
    sys.exit(main())
