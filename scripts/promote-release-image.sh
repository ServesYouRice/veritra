#!/bin/sh
# Promotes the release image: points IMAGE:RELEASE_TAG and IMAGE:latest at
# the exact digest that release.yml built and attested, then reads both tags
# back and refuses unless each names that digest.
#
# Usage: promote-release-image.sh IMAGE DIGEST RELEASE_TAG
#
# The source is IMAGE@DIGEST, never a tag: a tag can be moved between the
# build and the promotion, a digest cannot. Prints IMAGE:RELEASE_TAG@DIGEST.
# The previous image comes from previous-release-image.sh, not from latest.
set -eu

fail() { echo "promote-release-image: $*" >&2; exit 1; }

[ "$#" -eq 3 ] || fail "usage: promote-release-image.sh IMAGE DIGEST RELEASE_TAG"
IMAGE=$1 DIGEST=$2 RELEASE_TAG=$3
printf '%s\n' "$DIGEST" | grep -Eqx 'sha256:[0-9a-f]{64}' || fail "digest is not sha256:<64 hex>: $DIGEST"
printf '%s\n' "$IMAGE" | grep -Eqx '[a-z0-9./_-]+' || fail "image name is not a plain repository: $IMAGE"
printf '%s\n' "$RELEASE_TAG" | grep -Eqx 'v[0-9A-Za-z._-]+' || fail "release tag is not v<version>: $RELEASE_TAG"

docker buildx imagetools create --tag "$IMAGE:$RELEASE_TAG" --tag "$IMAGE:latest" "$IMAGE@$DIGEST" >&2

for tag in "$RELEASE_TAG" latest; do
  published=$(docker buildx imagetools inspect "$IMAGE:$tag" | sed -n 's/^Digest: *//p' | head -n 1)
  [ "$published" = "$DIGEST" ] || fail "$IMAGE:$tag names ${published:-no digest}, not the attested $DIGEST"
done
printf '%s:%s@%s\n' "$IMAGE" "$RELEASE_TAG" "$DIGEST"
