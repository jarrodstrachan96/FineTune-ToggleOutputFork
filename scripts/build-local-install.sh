#!/bin/zsh
# Build FineTune locally, ad-hoc sign it (no hardened runtime, so the bundled
# Sparkle framework loads), and install it to /Applications.
set -euo pipefail
cd "${0:A:h}/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
LOG=${LOG:-/tmp/finetune-build.log}
xcodebuild -project FineTune.xcodeproj -scheme FineTune -configuration Release \
  -derivedDataPath build -destination 'generic/platform=macOS' \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" \
  MARKETING_VERSION=1.9.0 CURRENT_PROJECT_VERSION=38 build > "$LOG" 2>&1 \
  || { grep -E 'error:' "$LOG" | sort -u; exit 1; }
A=build/Build/Products/Release/FineTune.app
F=$A/Contents/Frameworks/Sparkle.framework/Versions/B
ENT=$(mktemp)
codesign -d --entitlements - --xml "$A" > "$ENT" 2>/dev/null
/usr/libexec/PlistBuddy -c 'Delete :com.apple.security.get-task-allow' "$ENT" 2>/dev/null || true
for x in $F/XPCServices/Downloader.xpc $F/XPCServices/Installer.xpc $F/Updater.app $F/Autoupdate; do
  codesign --force --sign - --preserve-metadata=entitlements "$x" 2>/dev/null
done
codesign --force --sign - "$A/Contents/Frameworks/Sparkle.framework" 2>/dev/null
codesign --force --sign - --entitlements "$ENT" "$A" 2>/dev/null
codesign --verify --deep --strict "$A"
osascript -e 'tell application id "com.finetuneapp.FineTune" to quit' 2>/dev/null || true
for i in {1..10}; do pgrep -x FineTune >/dev/null || break; sleep 1; done
rm -rf /Applications/FineTune.app
ditto "$A" /Applications/FineTune.app
open /Applications/FineTune.app
sleep 4
pgrep -x FineTune >/dev/null && echo "Installed and running" || { echo "Not running after launch"; exit 1; }
