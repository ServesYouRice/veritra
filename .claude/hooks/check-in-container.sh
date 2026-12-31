#!/bin/bash
# For Windows, and for a Mac where check.sh cannot run: runs .claude/hooks/check.sh in a Linux
# container, because on the Windows host shell scripts and CRLF working files
# give false failures. Works on any host with Docker.
# Shared file: only the block marked REPO-SPECIFIC is per repo.
#
# It checks the commit at HEAD of this repository (any branch, a detached
# HEAD, or a `git worktree`), not the working files: it refuses to run while
# anything is uncommitted or untracked, because that would not be checked. In
# the container it clones that commit with LF line endings from the
# repository's own git directory (mounted read-only), prepares the tools, and
# runs check.sh, whose output it prints. Only when check.sh exits 0 and the
# tree it recorded equals this repository's HEAD^{tree}, before and after the
# run, does it write that tree to `git rev-parse --git-path
# claude-checks-passed`, the marker that require-checks.sh reads.
set -uo pipefail

# --- REPO-SPECIFIC ---------------------------------------------------------
# Ubuntu 24.04 with bash, git and curl: the system a cloud session has, whose
# package names session-start.sh uses.
IMAGE='buildpack-deps:noble-scm@sha256:d7b746095ec84f1113d5015af81d200d0cd383fa70b65417fb088f3e70f68377'
# The Flutter SDK for Linux and the desktop build are x64 only; a Mac with an
# Apple chip runs them through Docker's emulation. The volumes keep what takes
# long to download between runs.
DOCKER_ARGS=(--platform linux/amd64
  --mount 'type=volume,source=veritra-check-go,target=/root/go'
  --mount 'type=volume,source=veritra-check-cargo,target=/root/.cargo'
  --mount 'type=volume,source=veritra-check-rustup,target=/root/.rustup'
  --mount 'type=volume,source=veritra-check-flutter,target=/opt'
  --mount 'type=volume,source=veritra-check-pub,target=/root/.pub-cache')
# Adds what a cloud session's image already has (a C compiler, a JDK, Python,
# Go, rustup), then runs session-start.sh, which installs the rest. Ubuntu's
# older Go only fetches the release that server/go.mod names, checked against
# Go's checksum database; that release's own go and gofmt are then used.
# rustup fetches the Rust of rust-toolchain.toml.
PREPARE='
set -e
export DEBIAN_FRONTEND=noninteractive PATH="/root/.cargo/bin:$PATH"
apt-get update -q
apt-get install -yq --no-install-recommends build-essential ca-certificates default-jdk-headless golang-go python3 unzip xz-utils
goroot=$(cd server && GOTOOLCHAIN=auto /usr/bin/go env GOROOT)
ln -sf "$goroot/bin/go" "$goroot/bin/gofmt" /usr/local/bin/
if ! command -v rustup >/dev/null; then
  curl -fsSL -o /tmp/rustup-init https://static.rust-lang.org/rustup/archive/1.29.2/x86_64-unknown-linux-gnu/rustup-init
  echo "5be191e8c70a5007074254cb74d78dbfdd25cd5a61c27de7b8e5410122ec24f4  /tmp/rustup-init" | sha256sum -c -
  chmod +x /tmp/rustup-init
  /tmp/rustup-init -y --profile minimal --default-toolchain none --no-modify-path
fi
bash .claude/hooks/session-start.sh'
# ---------------------------------------------------------------------------

cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)" || exit 1
repo=$(basename "$PWD" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9_.-')

if [ "$IMAGE" = CHANGE_ME ]; then
  echo "This repository has not filled in .claude/hooks/check-in-container.sh (IMAGE)." >&2
  exit 1
fi
if ! command -v docker >/dev/null 2>&1; then
  echo "Docker is not installed (no docker command), so the checks cannot run here." >&2
  exit 1
fi
if ! docker info >/dev/null 2>&1; then
  echo "Docker is not running (docker info failed). Start Docker Desktop, wait until it is ready, and run this again." >&2
  exit 1
fi

if [ -n "$(git status --porcelain --untracked-files=normal)" ]; then
  echo "Refusing: the working tree has uncommitted or untracked changes, which would not be checked." >&2
  echo "Only the commit at HEAD is checked. Commit (or stash) them first:" >&2
  git status --short >&2
  exit 1
fi

commit=$(git rev-parse --verify 'HEAD^{commit}') || exit 1
tree=$(git rev-parse 'HEAD^{tree}') || exit 1
marker=$(git rev-parse --git-path claude-checks-passed)
# The git directory that holds the objects (the main one, from a worktree).
gitdir=$(cd "$(git rev-parse --git-common-dir)" && { pwd -W 2>/dev/null || pwd; }) || exit 1
# origin's main branch, when this clone has it (some checks compare with it).
base=''
git rev-parse --verify --quiet 'refs/remotes/origin/main^{commit}' >/dev/null && base='refs/remotes/origin/main'

name="${repo:-repo}-check-$$"
cleanup() { docker rm -f "$name" >/dev/null 2>&1; }
trap 'cleanup; exit 130' INT TERM

log=$(mktemp)
echo "Checking commit $commit (tree $tree) in $IMAGE"
# ${DOCKER_ARGS[@]+...}: macOS's bash 3.2 calls an empty array unset.
MSYS_NO_PATHCONV=1 docker run --rm --name "$name" \
  --mount "type=bind,source=$gitdir,target=/src.git,readonly" \
  ${DOCKER_ARGS[@]+"${DOCKER_ARGS[@]}"} \
  -e COMMIT="$commit" -e BASE="$base" -e PREPARE="$PREPARE" \
  "$IMAGE" bash -c '
set -uo pipefail
git config --global --add safe.directory "*"
git config --global core.autocrlf false
git init -q /work && cd /work || exit 1
git fetch -q --update-shallow /src.git "$COMMIT" && git checkout -q --detach FETCH_HEAD || { echo "FAIL could not clone $COMMIT"; exit 1; }
[ -z "$BASE" ] || git fetch -q --update-shallow /src.git "+$BASE:refs/remotes/origin/main" || echo "note: origin/main not copied"
# session-start.sh installs only in a cloud session, which this stands in for.
export CLAUDE_CODE_REMOTE=true CLAUDE_PROJECT_DIR=/work
start=$(date +%s)
bash -c "$PREPARE" >/tmp/prepare.log 2>&1 \
  || { echo "FAIL preparing the container:"; tail -20 /tmp/prepare.log; exit 1; }
echo "container prepared: $(( $(date +%s) - start ))s"
bash .claude/hooks/check.sh; status=$?
echo "checked tree: $(git rev-parse "HEAD^{tree}")"
exit $status' 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
trap - INT TERM

recorded=$(sed -n 's/^ALL CHECKS PASSED (recorded for tree \([0-9a-f]*\))$/\1/p' "$log" | tail -1)
checked=$(sed -n 's/^checked tree: \([0-9a-f]*\)$/\1/p' "$log" | tail -1)
rm -f "$log"
now=$(git rev-parse 'HEAD^{tree}')

if [ "$status" -ne 0 ]; then
  echo "Not recorded: check.sh failed in the container (exit $status)." >&2
  exit 1
fi
if [ -z "$recorded" ] || [ "$recorded" != "$tree" ] || [ "$checked" != "$tree" ] || [ "$now" != "$tree" ]; then
  echo "Not recorded: the tree checked (${recorded:-none}) is not this repository's HEAD tree ($now)." >&2
  exit 1
fi
echo "$tree" > "$marker"
echo "Recorded tree $tree in $marker: a push of this commit is unlocked."
