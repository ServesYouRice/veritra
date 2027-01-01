#!/usr/bin/env python3
"""Policy tests for the hosted release build (card VE-06).

Reads .github/workflows/release-build.yml, the release-checked job of
.github/workflows/ci.yml and .github/actions/release-checked/action.yml as
text (no YAML library is needed; the parser below understands the block
style these files use). The policy:

- every action is pinned to a full commit SHA (local ./ actions excepted);
- release-build.yml has no pull_request, pull_request_target or workflow_run
  trigger, and its top-level permissions are contents: read only;
- packages: write appears only on release-build.yml's upload and checked jobs
  and ci.yml's release-checked job;
- the upload job checks nothing out and runs no repository code;
- no run: block puts a ${{ }} expression into the shell text;
- ci.yml's release-checked job needs every other job of ci.yml (so it
  includes the jobs the CI evidence needs) and has continue-on-error, so a
  registry error cannot spoil the evidence; no other ci.yml job has
  continue-on-error or a job-level if: that could skip it silently;
- the upload job requires main to contain the commit (main's commit read
  first, then the compare API), and looks the tag up before it pushes, so an
  uploaded image is never replaced;
- both places that compute the tag refuse an odd committer date;
- the composite action never moves an existing checked-<commit> tag;
- the composite action creates checked-<commit> from a digest, never a tag,
  with --prefer-index=false so the digest stays the same;
- the manual "full" path passes require-image: "true";
- release-build.yml's concurrency group includes github.ref and github.sha and
  cancels nothing, so repeating an old run cannot stop the newest build, and
  no job has a concurrency group of its own;
- a run from another branch than main fails (the not-main job);
- release-build.yml's jobs name ubuntu-26.04, not a moving label, and the
  image artifact is kept seven days;
- every run: step with a pipe uses shell: bash (pipefail).

Each case below also breaks a copy of the files on purpose and requires the
policy to catch it, so the checks are shown to fail, not only to pass.
"""

from __future__ import annotations

import importlib.util
import re
import sys
from pathlib import Path
from typing import Callable

ROOT = Path(__file__).resolve().parents[1]
RELEASE_BUILD = ROOT / ".github/workflows/release-build.yml"
CI = ROOT / ".github/workflows/ci.yml"
ACTION = ROOT / ".github/actions/release-checked/action.yml"

DATE_CHECK = "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"
FORBIDDEN_TRIGGERS = ("pull_request", "pull_request_target", "workflow_run")
PACKAGE_WRITERS = {"release-build.yml": {"upload", "checked"}, "ci.yml": {"release-checked"}}
RUNNER = "ubuntu-26.04"
PINNED = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[0-9a-f]{40}")
# A run: line in the upload job that would run code from the repository.
REPOSITORY_CODE = re.compile(r"scripts/|\.github/|(^|[\s;&|(])\./|\b(sh|bash|python3?|go|cargo|make|node|npm|npx)\s")


def required_ci_jobs() -> tuple[str, ...]:
    spec = importlib.util.spec_from_file_location("check_ci_evidence", ROOT / "scripts/check-ci-evidence.py")
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return tuple(module.REQUIRED_CI_JOBS)


# --- a small reader for block-style YAML ---------------------------------

def significant(lines: list[str]) -> list[str]:
    """Lines without blank lines and full-line comments."""
    return [line for line in lines if line.strip() and not line.lstrip().startswith("#")]


def indent(line: str) -> int:
    return len(line) - len(line.lstrip(" "))


def children(lines: list[str], key: str, level: int) -> tuple[str, list[str]] | None:
    """The inline value and the deeper lines of `key:` at indentation level."""
    pattern = re.compile(rf"^ {{{level}}}(?:\"{re.escape(key)}\"|{re.escape(key)}):(.*)$")
    for index, line in enumerate(lines):
        match = pattern.match(line)
        if match:
            body = []
            for following in lines[index + 1:]:
                if following.strip() and indent(following) <= level:
                    break
                body.append(following)
            return match.group(1).strip(), body
    return None


def mapping_keys(body: list[str]) -> list[str]:
    body = significant(body)
    if not body:
        return []
    level = min(indent(line) for line in body)
    return [m.group(1) for line in body if indent(line) == level and (m := re.match(r"^\s*\"?([A-Za-z0-9_.-]+)\"?:", line))]


def jobs(text: str) -> dict[str, list[str]]:
    lines = significant(text.splitlines())
    found = children(lines, "jobs", 0)
    assert found is not None, "no jobs: block"
    result: dict[str, list[str]] = {}
    current = None
    for line in found[1]:
        match = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", line)
        if match:
            current = match.group(1)
            result[current] = []
        elif current is not None:
            result[current].append(line)
    return result


def run_blocks(lines: list[str]) -> list[str]:
    """The shell text of every run: key, inline or block scalar."""
    blocks = []
    for index, line in enumerate(lines):
        match = re.match(r"^(\s*)(- )?run:(.*)$", line)
        if not match:
            continue
        column = len(match.group(1)) + (2 if match.group(2) else 0)
        text = [match.group(3)]
        for following in lines[index + 1:]:
            if following.strip() and indent(following) <= column:
                break
            text.append(following)
        blocks.append("\n".join(text))
    return blocks


def steps(job_lines: list[str]) -> list[list[str]]:
    """The lines of each step of a job (steps at indentation 6)."""
    result: list[list[str]] = []
    for line in significant(job_lines):
        if re.match(r"^      - ", line):
            result.append([line])
        elif result and indent(line) > 6:
            result[-1].append(line)
    return result


def uses(lines: list[str]) -> list[str]:
    return [m.group(1).strip("\"'") for line in lines if (m := re.match(r"^\s*(?:- )?uses:\s*(\S+)", line))]


def permissions(lines: list[str], level: int) -> dict[str, str] | str | None:
    found = children(significant(lines), "permissions", level)
    if found is None:
        return None
    inline, body = found
    if inline:
        return inline
    return {m.group(1): m.group(2) for line in significant(body) if (m := re.match(r"^\s*([a-z-]+):\s*(\S+)", line))}


def writes_packages(perms: dict[str, str] | str | None) -> bool:
    if isinstance(perms, str):
        return perms == "write-all"
    return bool(perms) and perms.get("packages") == "write"


def inline_list(value: str) -> list[str]:
    value = value.strip()
    if value.startswith("[") and value.endswith("]"):
        return [item.strip() for item in value[1:-1].split(",") if item.strip()]
    return [value] if value else []


# --- the policy ------------------------------------------------------------

def violations(release: str, ci: str, action: str) -> list[str]:
    found: list[str] = []
    release_lines = release.splitlines()
    release_jobs = jobs(release)
    ci_jobs = jobs(ci)
    checked_job = ci_jobs.get("release-checked")
    if checked_job is None:
        found.append("ci.yml has no release-checked job")
        checked_job = []

    # Pinned actions: release-build.yml, ci.yml's new job, the composite action.
    for label, lines in (
        ("release-build.yml", release_lines),
        ("ci.yml release-checked", checked_job),
        ("action.yml", action.splitlines()),
    ):
        for action_ref in uses(significant(lines)):
            if action_ref.startswith("./"):
                continue
            if not PINNED.fullmatch(action_ref):
                found.append(f"{label}: {action_ref} is not pinned to a full commit SHA")

    # Triggers.
    on = children(significant(release_lines), "on", 0)
    if on is None:
        found.append("release-build.yml has no on: block")
    else:
        triggers = inline_list(on[0]) + mapping_keys(on[1])
        for trigger in FORBIDDEN_TRIGGERS:
            if trigger in triggers:
                found.append(f"release-build.yml is triggered by {trigger}")
        for line in significant(release_lines):
            for trigger in FORBIDDEN_TRIGGERS:
                if re.search(rf"\b{trigger}\b", line) and f"release-build.yml is triggered by {trigger}" not in found:
                    found.append(f"release-build.yml names {trigger}")

    # Top-level permissions.
    top = permissions(release_lines, 0)
    if top != {"contents": "read"}:
        found.append(f"release-build.yml top-level permissions are {top!r}, not contents: read")
    if writes_packages(permissions(ci.splitlines(), 0)):
        found.append("ci.yml grants packages: write at the top level")

    # packages: write only where it is needed.
    for label, workflow_jobs in (("release-build.yml", release_jobs), ("ci.yml", ci_jobs)):
        for name, lines in workflow_jobs.items():
            if writes_packages(permissions(lines, 4)) and name not in PACKAGE_WRITERS[label]:
                found.append(f"{label}: job {name} can write packages")

    # The upload job runs no repository code.
    upload = release_jobs.get("upload")
    if upload is None:
        found.append("release-build.yml has no upload job")
    else:
        for action_ref in uses(significant(upload)):
            if action_ref.startswith("actions/checkout@"):
                found.append("upload job checks out the repository")
            if action_ref.startswith("./"):
                found.append(f"upload job runs the repository action {action_ref}")
        for block in run_blocks(significant(upload)):
            if REPOSITORY_CODE.search(block):
                found.append(f"upload job runs repository code: {block.strip().splitlines()[0][:60]}")

    # No expression inside shell text.
    for label, lines in (
        ("release-build.yml", release_lines),
        ("ci.yml", ci.splitlines()),
        ("action.yml", action.splitlines()),
    ):
        for block in run_blocks(lines):
            if "${{" in block:
                found.append(f"{label}: a run: block contains ${{{{")

    # Every job of release-build.yml is gated on main (the notice job on the reverse).
    for name, lines in release_jobs.items():
        condition = children(significant(lines), "if", 4)
        guard = "github.ref != 'refs/heads/main'" if name == "not-main" else "github.ref == 'refs/heads/main'"
        if condition is None or not condition[0].startswith(guard):
            found.append(f"release-build.yml: job {name} does not start with the main guard")

    # CI marks an image checked only after every other job of ci.yml, which
    # includes every job the evidence needs.
    needs = children(significant(checked_job), "needs", 4)
    needed = set(inline_list(needs[0])) if needs is not None else set()
    others = set(ci_jobs) - {"release-checked"}
    if needed != others:
        found.append("ci.yml release-checked does not need every other ci.yml job")
    if not set(required_ci_jobs()) <= needed:
        found.append("ci.yml release-checked does not need every job in REQUIRED_CI_JOBS")
    for name in sorted(others):
        job = significant(ci_jobs[name])
        if children(job, "continue-on-error", 4) is not None:
            found.append(f"ci.yml: job {name} has continue-on-error")
        if children(job, "if", 4) is not None:
            found.append(f"ci.yml: job {name} has a job-level if:")
    condition = children(significant(checked_job), "if", 4)
    if condition is None or condition[0] != "github.event_name == 'push' && github.ref == 'refs/heads/main'":
        found.append("ci.yml release-checked does not run only on pushes to main")
    tolerant = children(significant(checked_job), "continue-on-error", 4)
    if tolerant is None or tolerant[0] != "true":
        found.append("ci.yml release-checked lacks continue-on-error: true")

    # The upload job requires main to contain the commit, and fails otherwise.
    if upload is not None:
        text = "\n".join(run_blocks(significant(upload)))
        if (
            'git/ref/heads/main" --jq .object.sha' not in text
            or 'compare/$GITHUB_SHA...$main_sha" --jq .status' not in text
            or "ahead|identical)" not in text
        ):
            found.append("upload job does not require main to contain the commit")
        lookup = text.find('imagetools inspect "$IMAGE:$TAG"')
        push = text.find("docker push")
        if push != -1 and (lookup == -1 or lookup > push):
            found.append("upload job pushes without looking the tag up first")
        if DATE_CHECK not in text:
            found.append("upload job does not check the committer date")
    action_text = "\n".join(run_blocks(action.splitlines()))
    if DATE_CHECK not in action_text:
        found.append("action.yml does not check the committer date")
    marked = action_text.find('imagetools inspect "$IMAGE:checked-$GITHUB_SHA" 2>&1')
    created = action_text.find("imagetools create")
    if marked == -1 or (created != -1 and marked > created):
        found.append("action.yml does not look up checked-<commit> before creating it")

    # checked-<commit> is created from the digest that was verified.
    creates = [block for block in run_blocks(action.splitlines()) if "imagetools create" in block]
    if not creates:
        found.append("action.yml never creates the checked tag")
    for block in creates:
        for line in block.splitlines():
            if "imagetools create" in line and not re.search(r'"\$IMAGE@\$[A-Za-z_]+"\s*$', line):
                found.append("action.yml creates the checked tag from a tag, not a digest")
            if "imagetools create" in line and "--prefer-index=false" not in line:
                found.append("action.yml creates the checked tag without --prefer-index=false")

    # The manual "full" path fails when there is no image.
    if 'require-image: "true"' not in "\n".join(significant(release_jobs.get("checked", []))):
        found.append('release-build.yml checked job does not pass require-image: "true"')

    # A run started from another branch, or an old run repeated, cannot cancel
    # the newest build of main.
    concurrency = children(significant(release_lines), "concurrency", 0)
    group = children(concurrency[1], "group", 2) if concurrency is not None else None
    expressions = group[0] if group is not None else ""
    for name in ("github.ref", "github.sha"):
        if not re.search(rf"\$\{{\{{ {re.escape(name)} \}}\}}", expressions):
            found.append(f"release-build.yml concurrency group does not include {name}")
    cancel = children(concurrency[1], "cancel-in-progress", 2) if concurrency is not None else None
    if cancel is None or cancel[0] != "false":
        found.append("release-build.yml concurrency cancels a running build")
    for name, lines in release_jobs.items():
        if children(significant(lines), "concurrency", 4) is not None:
            found.append(f"release-build.yml: job {name} has its own concurrency group")

    # A run from another branch fails instead of ending green with no image.
    refusals = run_blocks(significant(release_jobs.get("not-main", [])))
    if not refusals or refusals[-1].strip().splitlines()[-1].strip() != "exit 1":
        found.append("release-build.yml: a run from another branch does not fail")
    if any(re.match(r"^\s*(- )?continue-on-error:", line) for line in release_lines):
        found.append("release-build.yml has continue-on-error")

    # A named runner image, and an artifact that outlives a weekend.
    for name, lines in release_jobs.items():
        runner = children(significant(lines), "runs-on", 4)
        if runner is None or runner[0] != RUNNER:
            found.append(f"release-build.yml: job {name} does not run on {RUNNER}")
    kept = [m.group(1) for line in release_lines if (m := re.match(r"^\s*retention-days:\s*(\S+)\s*$", line))]
    if kept != ["7"]:
        found.append("release-build.yml does not keep the image artifact seven days")

    # Pipes run under pipefail.
    for name, lines in release_jobs.items():
        for step in steps(lines):
            # Shell lines only: not the block indicator (run: |) and not
            # case patterns such as "ahead|identical)".
            body = [
                line for block in run_blocks(step) for line in block.splitlines()
                if line.strip() not in ("|", "|-", ">", ">-") and not re.match(r"^\s*[A-Za-z0-9_*|-]+\)", line)
            ]
            if any(re.search(r"(^|[^|])\|([^|]|$)", line) for line in body) and not any(re.match(r"^\s*shell: bash\s*$", line) for line in step):
                found.append(f"release-build.yml: a step of job {name} pipes without shell: bash")
    return found


# --- cases -------------------------------------------------------------------

def texts() -> tuple[str, str, str]:
    return tuple(path.read_text(encoding="utf-8") for path in (RELEASE_BUILD, CI, ACTION))  # type: ignore[return-value]


def replaced(text: str, old: str, new: str) -> str:
    assert old in text, f"test fixture out of date: {old!r} not found"
    return text.replace(old, new, 1)


def test_the_committed_files_pass() -> None:
    found = violations(*texts())
    assert found == [], found


Mutation = Callable[[str, str, str], tuple[str, str, str]]


def broken(label: str, mutate: Mutation, expected: str) -> None:
    found = violations(*mutate(*texts()))
    assert any(expected in item for item in found), (label, found)


def test_pull_request_trigger_is_refused() -> None:
    broken(
        "pull_request",
        lambda r, c, a: (replaced(r, "  workflow_dispatch:\n", "  pull_request:\n  workflow_dispatch:\n"), c, a),
        "triggered by pull_request",
    )
    broken(
        "workflow_run",
        lambda r, c, a: (replaced(r, "  workflow_dispatch:\n", "  workflow_run:\n    workflows: [CI]\n  workflow_dispatch:\n"), c, a),
        "triggered by workflow_run",
    )
    broken(
        "pull_request_target",
        lambda r, c, a: (replaced(r, "  workflow_dispatch:\n", "  pull_request_target:\n  workflow_dispatch:\n"), c, a),
        "triggered by pull_request_target",
    )


def test_unpinned_actions_are_refused() -> None:
    broken(
        "tag instead of SHA in the build job",
        lambda r, c, a: (replaced(r, "actions/setup-go@d8cbb8045d7f43706b9177cceb36c1f91a6644d5", "actions/setup-go@v7"), c, a),
        "actions/setup-go@v7 is not pinned",
    )
    broken(
        "short SHA in ci.yml release-checked",
        lambda r, c, a: (r, replaced(c,
            "      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n"
            "        with:\n          persist-credentials: false\n          sparse-checkout: .github/actions",
            "      - uses: actions/checkout@3d3c42e # v7.0.1\n"
            "        with:\n          persist-credentials: false\n          sparse-checkout: .github/actions"), a),
        "ci.yml release-checked: actions/checkout@3d3c42e is not pinned",
    )
    broken(
        "action inside the composite action",
        lambda r, c, a: (r, c, replaced(a, "  steps:\n", "  steps:\n    - uses: docker/login-action@v3\n")),
        "action.yml: docker/login-action@v3 is not pinned",
    )


def test_top_level_permissions_stay_read_only() -> None:
    broken(
        "write-all",
        lambda r, c, a: (replaced(r, "permissions:\n  contents: read\n\n# Every commit", "permissions: write-all\n\n# Every commit"), c, a),
        "top-level permissions are 'write-all'",
    )
    broken(
        "packages at the top",
        lambda r, c, a: (replaced(r, "permissions:\n  contents: read\n\n# Every commit", "permissions:\n  contents: read\n  packages: write\n\n# Every commit"), c, a),
        "top-level permissions are",
    )


def test_packages_write_only_on_upload_and_checked() -> None:
    broken(
        "build job",
        lambda r, c, a: (replaced(r, "    timeout-minutes: 45\n    permissions:\n      contents: read\n",
                                  "    timeout-minutes: 45\n    permissions:\n      contents: read\n      packages: write\n"), c, a),
        "release-build.yml: job build can write packages",
    )
    broken(
        "evidence job",
        lambda r, c, a: (replaced(r, "      contents: read\n      actions: read\n", "      contents: read\n      actions: read\n      packages: write\n"), c, a),
        "release-build.yml: job evidence can write packages",
    )
    broken(
        "another ci.yml job",
        lambda r, c, a: (r, replaced(c, "  licenses:\n    runs-on: ubuntu-latest\n", "  licenses:\n    permissions: write-all\n    runs-on: ubuntu-latest\n"), a),
        "ci.yml: job licenses can write packages",
    )


def test_upload_job_runs_no_repository_code() -> None:
    broken(
        "checkout in upload",
        lambda r, c, a: (replaced(r, "      packages: write\n    steps:\n      # main must contain",
                                  "      packages: write\n    steps:\n      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n      # main must contain"), c, a),
        "upload job checks out the repository",
    )
    broken(
        "repository script in upload",
        lambda r, c, a: (replaced(r, "          docker tag \"$SOURCE\" \"$IMAGE:$TAG\"\n",
                                  "          docker tag \"$SOURCE\" \"$IMAGE:$TAG\"\n          sh scripts/notify-image.sh\n"), c, a),
        "upload job runs repository code",
    )
    broken(
        "local action in upload",
        lambda r, c, a: (replaced(r, "      - name: Summary\n", "      - uses: ./.github/actions/release-checked\n      - name: Summary\n"), c, a),
        "upload job runs the repository action",
    )


def test_no_expression_inside_shell_text() -> None:
    broken(
        "release-build.yml",
        lambda r, c, a: (replaced(r, "docker push \"$IMAGE:$TAG\"", "docker push \"$IMAGE:${{ steps.tag.outputs.tag }}\""), c, a),
        "release-build.yml: a run: block contains ${{",
    )
    broken(
        "inline run in ci.yml",
        lambda r, c, a: (r, replaced(c, 'run: echo "image=ghcr.io/${GITHUB_REPOSITORY,,}"', 'run: echo "image=ghcr.io/${{ github.repository }}"'), a),
        "ci.yml: a run: block contains ${{",
    )
    broken(
        "composite action",
        lambda r, c, a: (r, c, replaced(a, 'tag="main-$stamp-$GITHUB_SHA"', 'tag="main-$stamp-${{ github.sha }}"')),
        "action.yml: a run: block contains ${{",
    )


def test_every_job_is_gated_on_main() -> None:
    broken(
        "guard removed from build",
        lambda r, c, a: (replaced(r, "    if: github.ref == 'refs/heads/main' && !(github.event_name == 'workflow_dispatch' && inputs.full)\n    runs-on: ubuntu-26.04\n    timeout-minutes: 45",
                                  "    if: \"!(github.event_name == 'workflow_dispatch' && inputs.full)\"\n    runs-on: ubuntu-26.04\n    timeout-minutes: 45"), c, a),
        "job build does not start with the main guard",
    )


def test_release_checked_waits_for_the_evidence_jobs() -> None:
    broken(
        "a required job dropped from needs",
        lambda r, c, a: (r, replaced(c, "needs: [server, crypto, mobile, mobile-ios, desktop-linux,",
                                     "needs: [server, crypto, mobile, desktop-linux,"), a),
        "does not need every job in REQUIRED_CI_JOBS",
    )
    broken(
        "a job outside the evidence dropped from needs",
        lambda r, c, a: (r, replaced(c, " desktop-macos, compose-smoke,", " compose-smoke,"), a),
        "does not need every other ci.yml job",
    )
    broken(
        "a new ci.yml job not added to needs",
        lambda r, c, a: (r, replaced(c, "  licenses:\n    runs-on: ubuntu-latest\n",
                                     "  docs:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo docs\n\n  licenses:\n    runs-on: ubuntu-latest\n"), a),
        "does not need every other ci.yml job",
    )
    broken(
        "another job may fail quietly",
        lambda r, c, a: (r, replaced(c, "  licenses:\n    runs-on: ubuntu-latest\n", "  licenses:\n    continue-on-error: true\n    runs-on: ubuntu-latest\n"), a),
        "ci.yml: job licenses has continue-on-error",
    )
    broken(
        "another job may be skipped",
        lambda r, c, a: (r, replaced(c, "  licenses:\n    runs-on: ubuntu-latest\n", "  licenses:\n    if: github.event_name == 'pull_request'\n    runs-on: ubuntu-latest\n"), a),
        "ci.yml: job licenses has a job-level if:",
    )
    broken(
        "runs on pull requests",
        lambda r, c, a: (r, replaced(c, "    if: github.event_name == 'push' && github.ref == 'refs/heads/main'\n    needs:",
                                     "    if: github.ref == 'refs/heads/main'\n    needs:"), a),
        "does not run only on pushes to main",
    )


def test_release_checked_cannot_spoil_the_evidence() -> None:
    broken(
        "continue-on-error removed",
        lambda r, c, a: (r, replaced(c, "    continue-on-error: true\n", ""), a),
        "release-checked lacks continue-on-error: true",
    )
    broken(
        "continue-on-error false",
        lambda r, c, a: (r, replaced(c, "    continue-on-error: true\n", "    continue-on-error: false\n"), a),
        "release-checked lacks continue-on-error: true",
    )


def test_upload_requires_the_commit_on_main() -> None:
    broken(
        "compare check removed",
        lambda r, c, a: (replaced(r, "ahead|identical) echo", "*) echo"), c, a),
        "upload job does not require main to contain the commit",
    )


def test_upload_never_replaces_an_image() -> None:
    def no_lookup(r: str) -> str:
        start = r.index("      # One commit, one digest")
        end = r.index("      - name: Push and verify the digest")
        return r[:start] + r[end:]
    broken(
        "push without the lookup",
        lambda r, c, a: (no_lookup(r), c, a),
        "upload job pushes without looking the tag up first",
    )
    broken(
        "compared with the name main",
        lambda r, c, a: (replaced(r, 'compare/$GITHUB_SHA...$main_sha"', 'compare/$GITHUB_SHA...main"'), c, a),
        "upload job does not require main to contain the commit",
    )


def test_committer_date_is_checked() -> None:
    broken(
        "upload without the date check",
        lambda r, c, a: (replaced(r, DATE_CHECK, "."), c, a),
        "upload job does not check the committer date",
    )
    broken(
        "action without the date check",
        lambda r, c, a: (r, c, replaced(a, DATE_CHECK, ".")),
        "action.yml does not check the committer date",
    )


def test_checked_tag_is_never_moved() -> None:
    broken(
        "no lookup of checked-<commit>",
        lambda r, c, a: (r, c, replaced(a, 'if have="$(docker buildx imagetools inspect "$IMAGE:checked-$GITHUB_SHA" 2>&1)"', 'if have="$(false)"')),
        "does not look up checked-<commit> before creating it",
    )


def test_checked_tag_is_created_from_the_digest() -> None:
    broken(
        "created from the main tag",
        lambda r, c, a: (r, c, replaced(a, '"$IMAGE:checked-$GITHUB_SHA" "$IMAGE@$built"', '"$IMAGE:checked-$GITHUB_SHA" "$IMAGE:$TAG"')),
        "creates the checked tag from a tag, not a digest",
    )
    broken(
        "index preferred",
        lambda r, c, a: (r, c, replaced(a, "imagetools create --prefer-index=false --tag", "imagetools create --tag")),
        "without --prefer-index=false",
    )


def test_full_run_requires_an_image() -> None:
    broken(
        "require-image dropped",
        lambda r, c, a: (replaced(r, '          require-image: "true"\n', ""), c, a),
        'does not pass require-image: "true"',
    )
    broken(
        "require-image false",
        lambda r, c, a: (replaced(r, 'require-image: "true"', 'require-image: "false"'), c, a),
        'does not pass require-image: "true"',
    )


def test_concurrency_and_pipefail() -> None:
    broken(
        "ref left out of the group",
        lambda r, c, a: (replaced(r, "'release-build-build' }}-${{ github.ref }}", "'release-build-build' }}"), c, a),
        "concurrency group does not include github.ref",
    )
    broken(
        "commit left out of the group",
        lambda r, c, a: (replaced(r, "-${{ github.ref }}-${{ github.sha }}", "-${{ github.ref }}"), c, a),
        "concurrency group does not include github.sha",
    )
    broken(
        "older builds cancelled",
        lambda r, c, a: (replaced(r, "  cancel-in-progress: false\n", "  cancel-in-progress: true\n"), c, a),
        "concurrency cancels a running build",
    )
    broken(
        "a group on one job",
        lambda r, c, a: (replaced(r, "  upload:\n    needs: build\n", "  upload:\n    concurrency: upload\n    needs: build\n"), c, a),
        "job upload has its own concurrency group",
    )
    broken(
        "pipe without pipefail",
        lambda r, c, a: (replaced(r, "        id: load\n        shell: bash\n", "        id: load\n"), c, a),
        "a step of job upload pipes without shell: bash",
    )


def test_a_run_from_another_branch_fails() -> None:
    broken(
        "green without an image",
        lambda r, c, a: (replaced(r, "so nothing was built.\"\n          exit 1\n", "so nothing was built.\"\n"), c, a),
        "a run from another branch does not fail",
    )
    broken(
        "failure ignored",
        lambda r, c, a: (replaced(r, "      - name: Refuse the run\n", "      - name: Refuse the run\n        continue-on-error: true\n"), c, a),
        "release-build.yml has continue-on-error",
    )


def test_runner_and_retention() -> None:
    broken(
        "a moving runner label",
        lambda r, c, a: (replaced(r, "runs-on: ubuntu-26.04", "runs-on: ubuntu-latest"), c, a),
        "job not-main does not run on ubuntu-26.04",
    )
    broken(
        "artifact kept one day",
        lambda r, c, a: (replaced(r, "retention-days: 7", "retention-days: 1"), c, a),
        "does not keep the image artifact seven days",
    )


TESTS = (
    test_the_committed_files_pass,
    test_pull_request_trigger_is_refused,
    test_unpinned_actions_are_refused,
    test_top_level_permissions_stay_read_only,
    test_packages_write_only_on_upload_and_checked,
    test_upload_job_runs_no_repository_code,
    test_no_expression_inside_shell_text,
    test_every_job_is_gated_on_main,
    test_release_checked_waits_for_the_evidence_jobs,
    test_release_checked_cannot_spoil_the_evidence,
    test_upload_requires_the_commit_on_main,
    test_checked_tag_is_created_from_the_digest,
    test_full_run_requires_an_image,
    test_upload_never_replaces_an_image,
    test_committer_date_is_checked,
    test_checked_tag_is_never_moved,
    test_concurrency_and_pipefail,
    test_a_run_from_another_branch_fails,
    test_runner_and_retention,
)


if __name__ == "__main__":
    failures = 0
    for test in TESTS:
        try:
            test()
        except AssertionError as exc:
            failures += 1
            print(f"FAIL {test.__name__}: {str(exc)[:400]}", file=sys.stderr)
    if failures:
        raise SystemExit(1)
    print("Release build workflow tests passed")
