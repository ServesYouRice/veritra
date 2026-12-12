#!/usr/bin/env bash
# Builds the veritra-notify image locally (M7, D139); never pushes.
#
#   scripts/notify-image.sh [--image REPO]
#
# Same discipline as scripts/release-image.sh: a clean tree on a commit of
# freshly fetched origin/main, the SDK checks, a build from `git archive` of
# that commit (only committed files), tagged with it, then a Trivy scan.
# There is deliberately no push: the bot is an unreviewed build (its image
# carries org.veritra.unreviewed=true) and is not published while the
# release gate is closed (D05/D20). Publishing, with release.yml provenance
# like the server image, is a later change once G25 passes.
set -euo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
IMAGE="${VERITRA_NOTIFY_IMAGE_REPO:-ghcr.io/servesyourice/veritra-notify}"

while [ $# -gt 0 ]; do
  case "$1" in
    --image) IMAGE="${2:?--image needs a value}"; shift 2 ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

fail() { echo "notify-image: $*" >&2; exit 1; }
export GIT_NO_REPLACE_OBJECTS=1
export GIT_GRAFT_FILE=/dev/null/grafts
cd "$ROOT"
[ -z "$(git status --porcelain)" ] || fail "the tree is not clean"
git fetch -q origin main
git merge-base --is-ancestor HEAD origin/main || fail "HEAD is not on origin/main"
COMMIT="$(git rev-parse HEAD)"

sh scripts/check-sdk.sh test
sh scripts/check-sdk.sh lint
sh scripts/audit-rust.sh

CONTEXT="$(mktemp -d)"
trap 'rm -rf "$CONTEXT"' EXIT
git archive "$COMMIT" | tar -x -C "$CONTEXT"
docker buildx build --load \
  --file "$CONTEXT/sdk/notify/Dockerfile" \
  --build-arg "COMMIT=$COMMIT" \
  --tag "$IMAGE:unreviewed-$COMMIT" \
  "$CONTEXT"
[ "$(git rev-parse HEAD)" = "$COMMIT" ] || fail "HEAD moved during the build"
trivy image --exit-code 1 --severity HIGH,CRITICAL --scanners vuln,secret "$IMAGE:unreviewed-$COMMIT"
echo "built $IMAGE:unreviewed-$COMMIT (local only; not pushed)"
