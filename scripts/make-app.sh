#!/usr/bin/env bash
# Builds dist/Killdeer.app into dist/, ready to run or to be put in a dmg.
#
# SwiftPM produces bare executables, so the .app around them is assembled here:
# the universal binaries, Sparkle.framework, packaging/icons/{icon.icns,Assets.car},
# and packaging/Info.plist with the version and build time filled in.
#
#   scripts/make-app.sh                        # unsigned; for local use
#   scripts/make-app.sh --sign "Developer ID Application: ..."
#
# Signing takes a certificate, which the release workflow and local-deploy.sh
# have and an ordinary local build does not, so it is a flag rather than a step
# of its own. Nothing here talks to the network.
set -euo pipefail

cd "$(dirname "$0")/.."

IDENTITY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --sign)
      IDENTITY="${2:-}"
      if [ -z "$IDENTITY" ]; then
        echo "Error: --sign needs an identity." >&2
        exit 1
      fi
      shift 2
      ;;
    *)
      echo "Usage: scripts/make-app.sh [--sign <identity>]" >&2
      exit 1
      ;;
  esac
done

VERSION=$(tr -d '[:space:]' < VERSION)
if [ -z "$VERSION" ]; then
  echo "Error: VERSION is empty." >&2
  exit 1
fi

BUILD_EPOCH=${SOURCE_DATE_EPOCH-$(date +%s)}
if [[ ! "$BUILD_EPOCH" =~ ^[0-9]+$ ]]; then
  echo "Error: SOURCE_DATE_EPOCH must be a nonnegative integer." >&2
  exit 1
fi

# Both architectures, so that the one dmg runs on Intel and Apple Silicon alike.
# The flags have to match on every swift invocation below: --show-bin-path
# answers for the flags it is given, and answering for a different build would
# hand back a path that holds the wrong binary (or nothing at all).
ARCHS=(--arch arm64 --arch x86_64)

echo "Building Killdeer $VERSION (universal) ..."
swift build -c release "${ARCHS[@]}"
BIN_PATH=$(swift build -c release "${ARCHS[@]}" --show-bin-path)

APP="dist/Killdeer.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Both executables ride in the same bundle. The cask symlinks the cli out of
# Contents/MacOS into the Homebrew prefix, so a user who installs the app gets
# `killdeer` on their PATH without a second download to keep in step with it.
cp "$BIN_PATH/killdeer-app" "$APP/Contents/MacOS/killdeer-app"
cp "$BIN_PATH/killdeer" "$APP/Contents/MacOS/killdeer"

# Both architectures have to be in there. A single-architecture binary still
# runs on the machine that built it, so without this check the mistake would
# only show up on somebody else's Mac.
for binary in killdeer-app killdeer; do
  archs=$(lipo -archs "$APP/Contents/MacOS/$binary")
  case "$archs" in
    *arm64*) ;;
    *) echo "Error: $binary is missing arm64: $archs" >&2; exit 1 ;;
  esac
  case "$archs" in
    *x86_64*) ;;
    *) echo "Error: $binary is missing x86_64: $archs" >&2; exit 1 ;;
  esac
done

# killdeer-app finds it through its @executable_path/../Frameworks rpath (see
# Package.swift). ditto keeps the framework's Versions/Current symlinks, which
# cp -R without -P would not guarantee and which codesign requires.
mkdir -p "$APP/Contents/Frameworks"
ditto "$BIN_PATH/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

# The size-specific icon.icns and the matching asset catalog are committed and
# verified by scripts/generate-macos-icons.sh. A plain sips + iconutil pass would
# store 16/32px as PNG (icp4/icp5, which IconServices can miscolour) and leave
# no Assets.car, which gives Finder's list view a white frame on macOS 27.
cp packaging/icons/icon.icns packaging/icons/Assets.car "$APP/Contents/Resources/"

# Matched with the element around it rather than on its own. The comment at the
# top of packaging/Info.plist names the placeholder to explain it, and a bare
# s/__VERSION__/0.2.4/ rewrote that sentence into nonsense in every shipped copy.
# The guard is narrowed the same way, or the comment would trip it every time.
sed "s|<string>__VERSION__</string>|<string>${VERSION}</string>|g" \
  packaging/Info.plist > "$APP/Contents/Info.plist"
plutil -insert KilldeerBuildEpoch -integer "$BUILD_EPOCH" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
if grep -q "<string>__VERSION__</string>" "$APP/Contents/Info.plist"; then
  echo "Error: the version placeholder is still in the Info.plist." >&2
  exit 1
fi
# An app built without a usable key cannot verify any update, and once it is
# installed nothing can reach it again but a manual download.
ED_KEY=$(plutil -extract SUPublicEDKey raw "$APP/Contents/Info.plist")
if [ "$(printf '%s' "$ED_KEY" | base64 -d 2>/dev/null | wc -c | tr -d ' ')" != 32 ]; then
  echo "Error: SUPublicEDKey in packaging/Info.plist is not a Sparkle public key: $ED_KEY" >&2
  exit 1
fi

if [ -n "$IDENTITY" ]; then
  # Signed inside out. `killdeer` is a second Mach-O in Contents/MacOS, which
  # codesign treats as nested code: signing the bundle without having signed it
  # first seals a binary that carries no signature of its own, and notarization
  # rejects that.
  #
  # --options runtime (the hardened runtime) is what notarization requires, and
  # it is required on the nested binary too; --timestamp is what keeps the
  # signature valid after the certificate expires.
  #
  # Sparkle ships ad hoc signed, and the hardened runtime's library validation
  # refuses to load code signed by another team, so every piece of it is signed
  # again, innermost first, as Sparkle's documentation lists them. Downloader
  # keeps whatever entitlements Sparkle gave it, as that documentation asks;
  # --deep would sign everything alike and drop them.
  echo "Signing with: $IDENTITY"
  SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" \
    "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" \
    --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" \
    "$SPARKLE/Versions/B/Autoupdate"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" \
    "$SPARKLE/Versions/B/Updater.app"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPARKLE"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" \
    "$APP/Contents/MacOS/killdeer"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP"
fi

echo "Built $APP"
