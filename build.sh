#!/bin/bash
# Builds build/Simpfony.app. Needs the Xcode Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Simpfony.app
SDK=$(xcrun --sdk macosx --show-sdk-path)
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for ARCH in arm64 x86_64; do
  echo "Compiling for $ARCH..."
  xcrun swiftc -O -parse-as-library -sdk "$SDK" -target "$ARCH-apple-macos14.2" \
    Sources/*.swift -o "build/Simpfony-$ARCH"
done
lipo -create build/Simpfony-arm64 build/Simpfony-x86_64 -output "$APP/Contents/MacOS/Simpfony"
rm build/Simpfony-arm64 build/Simpfony-x86_64

cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

echo
echo "Built $APP"
echo "Install:  cp -R $APP /Applications/ && open /Applications/Simpfony.app"
