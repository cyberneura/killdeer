#!/usr/bin/env bash
# Signs a release dmg for Sparkle and writes dist/appcast.xml, the feed that
# Check for Updates… reads (SUFeedURL points at it in the latest Release).
#
#   SPARKLE_ED_PRIVATE_KEY=<base64 key> scripts/make-appcast.sh dist/Killdeer_<version>_universal.dmg
#
# Run it on the dmg as it will be uploaded: after notarization and stapling,
# both of which change the file and so the signature. Needs the Sparkle tools
# that scripts/make-app.sh resolved into .build/artifacts.
#
# The feed has one item, the version being released. Everything in it is read
# from the app inside the dmg, and the signature is checked against that app's
# SUPublicEDKey before the feed is written, so a secret that is not the
# counterpart of the shipped key stops here instead of in every user's updater.
set -euo pipefail

cd "$(dirname "$0")/.."

if [ $# -ne 1 ] || [ ! -f "$1" ]; then
  echo "Usage: SPARKLE_ED_PRIVATE_KEY=... scripts/make-appcast.sh <dmg>" >&2
  exit 1
fi
DMG="$1"
OUT="dist/appcast.xml"

if [ -z "${SPARKLE_ED_PRIVATE_KEY:-}" ]; then
  echo "Error: SPARKLE_ED_PRIVATE_KEY is not set." >&2
  exit 1
fi

SIGN_UPDATE=".build/artifacts/sparkle/Sparkle/bin/sign_update"
if [ ! -x "$SIGN_UPDATE" ]; then
  echo "Error: $SIGN_UPDATE not found. Run scripts/make-app.sh (or swift package resolve) first." >&2
  exit 1
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/killdeer-appcast.XXXXXX")
MOUNT="$WORK/mount"
cleanup() {
  if [ -d "$MOUNT/Killdeer.app" ]; then
    hdiutil detach "$MOUNT" -quiet || hdiutil detach "$MOUNT" -force -quiet || true
  fi
  rm -rf "$WORK" || true
}
trap cleanup EXIT

mkdir "$MOUNT"
hdiutil attach "$DMG" -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" -quiet
PLIST="$MOUNT/Killdeer.app/Contents/Info.plist"
read_key() { plutil -extract "$1" raw "$PLIST"; }
BUNDLE_VERSION=$(read_key CFBundleVersion)
SHORT_VERSION=$(read_key CFBundleShortVersionString)
MIN_SYSTEM=$(read_key LSMinimumSystemVersion)
PUBLIC_KEY=$(read_key SUPublicEDKey)
FEED_URL=$(read_key SUFeedURL)
hdiutil detach "$MOUNT" -quiet

# The enclosure lives next to the feed, in the Release of this version, so the
# download URL is the feed's with latest/ replaced by the tag.
case "$FEED_URL" in
  https://github.com/*/*/releases/latest/download/appcast.xml) ;;
  *)
    echo "Error: SUFeedURL is not a GitHub latest-release asset: $FEED_URL" >&2
    exit 1
    ;;
esac
REPO_URL=${FEED_URL%/releases/latest/download/appcast.xml}
DMG_NAME=$(basename "$DMG")
DMG_URL="$REPO_URL/releases/download/v${SHORT_VERSION}/${DMG_NAME}"
case "$DMG_NAME" in
  *"_${SHORT_VERSION}_"*) ;;
  *)
    echo "Error: $DMG_NAME does not carry the version of the app inside it ($SHORT_VERSION)." >&2
    exit 1
    ;;
esac

LENGTH=$(stat -f %z "$DMG")
# The key goes in on standard input so that it never appears in a process
# listing or a file.
SIGNATURE=$(printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$SIGN_UPDATE" --ed-key-file - -p "$DMG")
swift scripts/verify-ed25519.swift "$PUBLIC_KEY" "$DMG" "$SIGNATURE"

PUB_DATE=$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")
cat > "$WORK/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Killdeer</title>
    <link>$REPO_URL</link>
    <item>
      <title>Killdeer $SHORT_VERSION</title>
      <pubDate>$PUB_DATE</pubDate>
      <link>$REPO_URL/releases/tag/v$SHORT_VERSION</link>
      <sparkle:version>$BUNDLE_VERSION</sparkle:version>
      <sparkle:shortVersionString>$SHORT_VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MIN_SYSTEM</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>$REPO_URL/releases/tag/v$SHORT_VERSION</sparkle:fullReleaseNotesLink>
      <enclosure url="$DMG_URL" length="$LENGTH" type="application/octet-stream" sparkle:edSignature="$SIGNATURE"/>
    </item>
  </channel>
</rss>
XML
xmllint --noout "$WORK/appcast.xml"
mv "$WORK/appcast.xml" "$OUT"
echo "Wrote $OUT for Killdeer $SHORT_VERSION ($DMG_URL)"
