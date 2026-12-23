#!/bin/sh
# Prints the container image of the last published release, as that release's
# container-image-digest.txt names it (IMAGE:TAG@sha256:...), or "none" when
# nothing is published yet. release.yml keeps it as previous-image.txt: the
# binary a rollback of RELEASE_TAG goes back to.
#
# Usage: previous-release-image.sh OWNER/REPO RELEASE_TAG
#
# It reads published releases, not the registry's latest tag: latest moves
# before the release is published, so a re-run of a failed release would
# otherwise name its own first attempt.
set -eu

fail() { echo "previous-release-image: $*" >&2; exit 1; }

[ "$#" -eq 2 ] || fail "usage: previous-release-image.sh OWNER/REPO RELEASE_TAG"
REPO=$1 RELEASE_TAG=$2
err=$(mktemp)
trap 'rm -f "$err"' EXIT

if ! release=$(gh api "repos/$REPO/releases/latest" --jq '[.tag_name, (.assets[] | select(.name == "container-image-digest.txt") | .url)] | join(" ")' 2>"$err"); then
  if grep -q 'HTTP 404' "$err"; then
    echo none
    exit 0
  fi
  cat "$err" >&2
  fail "could not read the latest published release of $REPO"
fi
tag=${release%% *}
url=${release#"$tag"}
url=${url# }
[ -n "$tag" ] || fail "the latest published release has no tag"
[ "$tag" != "$RELEASE_TAG" ] || fail "$RELEASE_TAG is already the latest published release"
[ -n "$url" ] || fail "release $tag has no container-image-digest.txt"
line=$(gh api -H 'Accept: application/octet-stream' "$url" | head -n 1)
printf '%s\n' "$line" | grep -Eqx '[a-z0-9./_-]+:v[0-9A-Za-z._-]+@sha256:[0-9a-f]{64}' \
  || fail "release $tag's container-image-digest.txt does not name an image by digest"
printf '%s\n' "$line"
