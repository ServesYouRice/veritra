#!/bin/sh
# Promotes the release image: points IMAGE:RELEASE_TAG and IMAGE:latest at
# the exact digest that release.yml built and attested, then reads both tags
# back and refuses unless each names that digest.
#
# Usage: promote-release-image.sh IMAGE DIGEST RELEASE_TAG PREVIOUS_FILE
#
# The source is IMAGE@DIGEST, never a tag: a tag can be moved between the
# build and the promotion, a digest cannot. Prints IMAGE:RELEASE_TAG@DIGEST.
# Before moving latest it writes the image latest named until now to
# PREVIOUS_FILE (IMAGE@sha256:..., or "none" on the first release): the
# binary a rollback goes back to, kept with the release.
set -eu

fail() { echo "promote-release-image: $*" >&2; exit 1; }

[ "$#" -eq 4 ] || fail "usage: promote-release-image.sh IMAGE DIGEST RELEASE_TAG PREVIOUS_FILE"
IMAGE=$1 DIGEST=$2 RELEASE_TAG=$3 PREVIOUS_FILE=$4
printf '%s\n' "$DIGEST" | grep -Eqx 'sha256:[0-9a-f]{64}' || fail "digest is not sha256:<64 hex>: $DIGEST"
printf '%s\n' "$IMAGE" | grep -Eqx '[a-z0-9./_-]+' || fail "image name is not a plain repository: $IMAGE"
printf '%s\n' "$RELEASE_TAG" | grep -Eqx 'v[0-9A-Za-z._-]+' || fail "release tag is not v<version>: $RELEASE_TAG"

# Only a tag that does not exist yet means a first release; any other
# failure (network, auth) stops the promotion.
err=$(mktemp)
trap 'rm -f "$err"' EXIT
if previous=$(docker buildx imagetools inspect "$IMAGE:latest" 2>"$err"); then
  previous=$(printf '%s\n' "$previous" | sed -n 's/^Digest: *//p' | head -n 1)
  printf '%s\n' "$previous" | grep -Eqx 'sha256:[0-9a-f]{64}' || fail "$IMAGE:latest has no readable digest"
  printf '%s@%s\n' "$IMAGE" "$previous" > "$PREVIOUS_FILE"
elif grep -Eqi 'not found|manifest unknown' "$err"; then
  echo none > "$PREVIOUS_FILE"
else
  cat "$err" >&2
  fail "could not read the current $IMAGE:latest"
fi

docker buildx imagetools create --tag "$IMAGE:$RELEASE_TAG" --tag "$IMAGE:latest" "$IMAGE@$DIGEST" >&2

for tag in "$RELEASE_TAG" latest; do
  published=$(docker buildx imagetools inspect "$IMAGE:$tag" | sed -n 's/^Digest: *//p' | head -n 1)
  [ "$published" = "$DIGEST" ] || fail "$IMAGE:$tag names ${published:-no digest}, not the attested $DIGEST"
done
printf '%s:%s@%s\n' "$IMAGE" "$RELEASE_TAG" "$DIGEST"
