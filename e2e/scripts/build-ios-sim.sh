#!/bin/bash
# Builds the iOS app for the simulator, ad-hoc signed (an unsigned build can't use the Keychain, so
# pairing would fail with -34018). Output: iOSClient/build/DerivedData/Build/Products/Debug-iphonesimulator/Akibaru.app
# Simulator: IOS_SIM="iPhone 17 Pro" (default).
set -euo pipefail
cd "$(dirname "$0")/../.."
xcodebuild \
  -project iOSClient/Akibaru.xcodeproj \
  -scheme Akibaru \
  -destination "platform=iOS Simulator,name=${IOS_SIM:-iPhone 17 Pro}" \
  -derivedDataPath iOSClient/build/DerivedData \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  CODE_SIGN_IDENTITY=- \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= \
  build
echo "built: $(pwd)/iOSClient/build/DerivedData/Build/Products/Debug-iphonesimulator/Akibaru.app"
