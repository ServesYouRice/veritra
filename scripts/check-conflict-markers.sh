#!/usr/bin/env sh
# Fails when a tracked text file still holds merge conflict markers, as
# docs/crypto.md did after an unresolved merge reached main. Only the opening
# and closing markers are matched: a bare "=======" is also a Markdown
# heading underline.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
status=0
found=$(git -C "$ROOT" grep -nIE '^(<<<<<<<|>>>>>>>)( |$)' -- .) || status=$?
case $status in
  0)
    echo "Merge conflict markers left in:" >&2
    echo "$found" >&2
    exit 1
    ;;
  1) ;;
  *)
    echo "check-conflict-markers: git grep failed" >&2
    exit 1
    ;;
esac
