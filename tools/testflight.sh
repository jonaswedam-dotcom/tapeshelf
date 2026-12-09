#!/bin/zsh
# Builds Tapeshelf for the App Store and uploads it to TestFlight.
# Needs: a paid Apple Developer team signed in to Xcode (Settings > Accounts),
# and the app created once in App Store Connect with bundle ID com.jonaswedam.tapeshelf.
# Usage: tools/testflight.sh <TEAM_ID>
set -euo pipefail
TEAM="${1:?Pass your paid team ID (developer.apple.com > Membership details)}"
ROOT="${0:A:h:h}"
BUILD_NO="$(date +%Y%m%d%H%M)"   # every upload needs a higher build number
OUT="$ROOT/ios/build/testflight"
rm -rf "$OUT"; mkdir -p "$OUT"

node "$ROOT/tools/build.mjs"
cd "$ROOT/ios"
sed -i '' "s/DEVELOPMENT_TEAM: .*/DEVELOPMENT_TEAM: $TEAM/" project.yml
xcodegen generate --quiet

xcodebuild -project Tapeshelf.xcodeproj -scheme Tapeshelf -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$OUT/Tapeshelf.xcarchive" \
  -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$BUILD_NO" archive -quiet

cat > "$OUT/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
EOF

xcodebuild -exportArchive -archivePath "$OUT/Tapeshelf.xcarchive" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -exportPath "$OUT" -allowProvisioningUpdates
echo "Uploaded build $BUILD_NO. It shows up in App Store Connect > TestFlight after processing (5 to 30 minutes)."
