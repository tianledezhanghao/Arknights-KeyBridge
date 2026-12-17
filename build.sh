#!/bin/zsh
set -eu
cd "${0:A:h}"
app=build/KeyBridge.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
swiftc -O Sources/*.swift -o "$app/Contents/MacOS/KeyBridge"
codesign --force --sign "${KEYBRIDGE_SIGN_IDENTITY:--}" --identifier local.lewis.ArknightsKeyBridge "$app"
codesign --verify --strict "$app"
