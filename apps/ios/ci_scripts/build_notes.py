#!/usr/bin/env python3
"""Write the "What's new" notes the app shows the first time a build opens.

Run by `ci_post_clone.sh` for Xcode Cloud's Beta archive only. Reads the
first-parent history of `apps/ios` on the checked-out commit, keeps the newest
user-facing changes and writes `apps/ios/Resources/BuildNotes.json`:

    {"build": "265", "commit": "<sha>", "changes": [{"sha", "title", "date"}]}

newest first. The file is gitignored; without it the app shows no notes.

Standard library only and Python 3.9 compatible, since Xcode Cloud's
`python3` may be old. It never fails the build: any error writes no file,
prints one line and exits 1, which the hook ignores.

    python3 build_notes.py --repo <checkout> --out <file> [--build N] [--limit 30]
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile

PATHSPEC = "apps/ios"
DEFAULT_LIMIT = 30
# How far back to read when picking changes: enough first-parent commits to
# fill the limit even when most of them are skipped.
SCAN = 400
# A shallow clone is deepened by this many commits, at most once.
DEEPEN = 600
GIT_TIMEOUT = 60

SKIPPED_TYPES = {"chore", "docs", "test", "tests", "ci", "build", "style", "refactor"}
# `fix(coach): `, `feat(ios)!: `, `perf: `. Lowercase only, so a plain subject
# such as `iOS: grouped Settings` or `Activity: roomier layout` is kept whole.
CONVENTIONAL = re.compile(r"^(?P<type>[a-z]+)(?:\([^)]*\))?!?:\s+")
PR_SUFFIX = re.compile(r"\s*\(#\d+\)\s*$")
REVERT = re.compile(r'^Revert "(?P<subject>.+)"\s*$')


def clean(subject):
    """The note for a commit subject, or None when it isn't user-facing."""
    subject = subject.strip()
    if not subject or subject.startswith("Merge ") or REVERT.match(subject):
        return None
    match = CONVENTIONAL.match(subject)
    if match:
        if match.group("type") in SKIPPED_TYPES:
            return None
        subject = subject[match.end():]
    subject = PR_SUFFIX.sub("", subject).strip()
    if not subject:
        return None
    first_word = subject.split()[0]
    # "iOS", "iPhone" and other words that already carry a capital stay as written.
    if first_word == first_word.lower():
        subject = subject[0].upper() + subject[1:]
    return subject


def select(commits, limit=DEFAULT_LIMIT):
    """Notes for `commits` (dicts with sha, subject, date; newest first).

    A revert removes itself and the change it reverts, so a change that was
    backed out never shows as new.
    """
    reverted = set()
    for commit in commits:
        match = REVERT.match(commit["subject"].strip())
        if match:
            reverted.add(match.group("subject").strip())
    changes = []
    for commit in commits:
        if commit["subject"].strip() in reverted:
            continue
        title = clean(commit["subject"])
        if title is None:
            continue
        changes.append({"sha": commit["sha"], "title": title, "date": commit["date"]})
        if len(changes) >= limit:
            break
    return changes


def git(repo, *args):
    return subprocess.run(
        ["git", "-C", repo, *args],
        check=True, capture_output=True, text=True, timeout=GIT_TIMEOUT,
    ).stdout


def deepen_if_shallow(repo):
    """Best effort: a shallow clone just yields fewer notes if this fails."""
    try:
        if git(repo, "rev-parse", "--is-shallow-repository").strip() == "true":
            git(repo, "fetch", "--quiet", "--no-tags", "--deepen=%d" % DEEPEN)
    except (subprocess.SubprocessError, OSError):
        pass


def read_commits(repo):
    out = git(repo, "log", "--first-parent", "-n", str(SCAN),
              "--format=%H%x1f%s%x1f%cI%x1e", "HEAD", "--", PATHSPEC)
    commits = []
    for record in out.split("\x1e"):
        record = record.strip("\n")
        if not record:
            continue
        sha, subject, date = record.split("\x1f")
        commits.append({"sha": sha, "subject": subject, "date": date})
    return commits


def write_atomically(path, payload):
    directory = os.path.dirname(os.path.abspath(path))
    handle, temporary = tempfile.mkstemp(prefix=".BuildNotes.", dir=directory)
    try:
        os.chmod(temporary, 0o644)  # mkstemp creates 0600; bundle files are world-readable
        with os.fdopen(handle, "w") as file:
            json.dump(payload, file, indent=2, ensure_ascii=False)
            file.write("\n")
        os.replace(temporary, path)
    except BaseException:
        if os.path.exists(temporary):
            os.unlink(temporary)
        raise


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--repo", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--build", default="")
    parser.add_argument("--limit", type=int, default=DEFAULT_LIMIT)
    args = parser.parse_args(argv)
    try:
        deepen_if_shallow(args.repo)
        commit = git(args.repo, "rev-parse", "HEAD").strip()
        changes = select(read_commits(args.repo), args.limit)
        if not changes:
            raise ValueError("no user-facing changes under %s" % PATHSPEC)
        write_atomically(args.out, {"build": args.build, "commit": commit, "changes": changes})
    except Exception as error:  # never fail the build over release notes
        print("Build notes skipped: %s" % (str(error).splitlines() or [type(error).__name__])[0],
              file=sys.stderr)
        return 1
    print("Build notes: %d changes for build %s" % (len(changes), args.build or "?"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
