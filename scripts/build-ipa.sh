#!/bin/bash
# Builds build/QBRemote.ipa on a Mac with Xcode 27.
# The result is unsigned: sign it with your Apple ID (for example with AltStore or Sideloadly) to install it.
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf build/DerivedData build/Payload build/QBRemote.ipa

xcodebuild build \
  -project QBRemote.xcodeproj -scheme QBRemote -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO

# An .ipa is a zip archive with the app inside a folder named Payload.
mkdir -p build/Payload
cp -R build/DerivedData/Build/Products/Release-iphoneos/QBRemote.app build/Payload/
(cd build && zip -qry QBRemote.ipa Payload)
rm -rf build/Payload
echo "Built $PWD/build/QBRemote.ipa"
