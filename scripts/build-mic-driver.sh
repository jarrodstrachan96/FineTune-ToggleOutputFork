#!/bin/zsh
# Builds the FineTune Mic virtual audio driver (FineTuneMic/) as a universal
# AudioServerPlugIn bundle: build/FineTuneMic.driver, or the path given as the
# first argument (the Xcode build phase uses that). Needs only the Command Line
# Tools. FineTune embeds it and installs it to /Library/Audio/Plug-Ins/HAL when
# the user turns on the input EQ.
set -euo pipefail
cd "${0:A:h}/.."

OUT=${1:-build/FineTuneMic.driver}
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"

DEFINES=(
  -DkDriver_Name='"FineTuneMic"'
  -DkPlugIn_BundleID='"com.finetuneapp.FineTune.MicDriver"'
  -DkPlugIn_Icon='"FineTuneMic.icns"'
  -DkHas_Driver_Name_Format=false
  -DkManufacturer_Name='"FineTune"'
  # Device 1: the microphone apps record from
  -DkDevice_Name='"FineTune Mic"'
  -DkDevice_IsHidden=false
  -DkDevice_HasInput=true
  -DkDevice_HasOutput=false
  # Device 2: hidden twin FineTune writes the processed audio into
  -DkDevice2_Name='"FineTune Mic Feed"'
  -DkDevice2_IsHidden=true
  -DkDevice2_HasInput=false
  -DkDevice2_HasOutput=true
  -DkNumber_Of_Channels=2
  -DkCanBeDefaultSystemDevice=false
)

clang -bundle -O2 -arch arm64 -arch x86_64 -mmacosx-version-min=12.0 \
  -Wno-deprecated-declarations -Wno-format-extra-args \
  "${DEFINES[@]}" \
  -framework CoreAudio -framework CoreFoundation -framework Accelerate \
  FineTuneMic/FineTuneMic.c -o "$OUT/Contents/MacOS/FineTuneMic"

cp FineTuneMic/Info.plist "$OUT/Contents/Info.plist"
cp FineTuneMic/FineTuneMic.icns "$OUT/Contents/Resources/"
cp FineTuneMic/LICENSE-BlackHole "$OUT/Contents/Resources/"
codesign --force --sign - "$OUT" >/dev/null 2>&1 || true
echo "Built $OUT"
