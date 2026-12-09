#!/bin/zsh
# Builds FinerTune.app (universal, Release) with the FinerTune Mic driver embedded,
# and signs it: build/FinerTune.app.
#
#   scripts/build-app.sh                 # version from scripts/version.env
#   VERSION=1.9.0.2 BUILD=39 scripts/build-app.sh
#
# Signing: uses the "FinerTune Local Signing" certificate if it's in your keychain
# (create it once with scripts/create-signing-identity.sh) so macOS keeps FinerTune's
# Microphone, Audio Capture and Accessibility permissions across updates. Without
# it the app is ad-hoc signed, and macOS may ask for those permissions again after
# every update. Override with SIGN_IDENTITY="Name" or SIGN_IDENTITY=-.
set -euo pipefail
cd "${0:A:h}/.."
ENV_VERSION=${VERSION:-}; ENV_BUILD=${BUILD:-}
source scripts/version.env
VERSION=${ENV_VERSION:-$VERSION}; BUILD=${ENV_BUILD:-$BUILD}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
LOG=${LOG:-/tmp/finetune-build.log}

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  if security find-certificate -c "FinerTune Local Signing" >/dev/null 2>&1; then
    SIGN_IDENTITY="FinerTune Local Signing"
  else
    SIGN_IDENTITY="-"
  fi
fi

echo "Building FinerTune $VERSION ($BUILD), signing with: $SIGN_IDENTITY"
xcodebuild -project FineTune.xcodeproj -scheme FineTune -configuration Release \
  -derivedDataPath build -destination 'generic/platform=macOS' \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" build > "$LOG" 2>&1 \
  || { grep -E 'error:' "$LOG" | sort -u; echo "Build failed; full log: $LOG"; exit 1; }

A=build/FinerTune.app
rm -rf "$A"
ditto build/Build/Products/Release/FinerTune.app "$A"

# The Xcode build phase embeds the driver; rebuild it here too so a release always
# carries a fresh copy even if that phase was skipped.
scripts/build-mic-driver.sh >/dev/null
rm -rf "$A/Contents/Resources/FinerTuneMic.driver"
ditto build/FinerTuneMic.driver "$A/Contents/Resources/FinerTuneMic.driver"

ENT=$(mktemp)
codesign -d --entitlements - --xml "$A" > "$ENT" 2>/dev/null
/usr/libexec/PlistBuddy -c 'Delete :com.apple.security.get-task-allow' "$ENT" 2>/dev/null || true
codesign --force --sign "$SIGN_IDENTITY" "$A/Contents/Resources/FinerTuneMic.driver"
codesign --force --sign "$SIGN_IDENTITY" --entitlements "$ENT" "$A"
rm -f "$ENT"
codesign --verify --deep --strict "$A"
echo "Built $A"
