#!/usr/bin/env bash
# Exits 0 only when the tag is not a published GitHub Release.
#
#   GH_REPO=owner/repo scripts/check-unpublished.sh v1.2.3
#
# releases/tags/<tag> answers for published releases only (a draft has no tag
# yet), so a 404 means "not published". Any other answer, a rate limit or an
# outage included, stops the caller: reading it as "not published" would
# overwrite the assets of a release people already download.
set -euo pipefail

if [ $# -ne 1 ] || [ -z "${GH_REPO:-}" ]; then
  echo "Usage: GH_REPO=owner/repo scripts/check-unpublished.sh <tag>" >&2
  exit 2
fi
TAG="$1"

status=$(gh api "repos/${GH_REPO}/releases/tags/${TAG}" --silent --include 2>/dev/null \
  | head -n 1 | awk '{print $2}' || true)
case "$status" in
  404)
    echo "${TAG} is not published yet."
    ;;
  200)
    echo "::error::${TAG} is already published; its assets are not replaced."
    exit 1
    ;;
  *)
    echo "::error::could not tell whether ${TAG} is published (HTTP ${status:-none}). Not guessing."
    exit 1
    ;;
esac
