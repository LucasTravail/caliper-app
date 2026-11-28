#!/usr/bin/env bash
# One-time setup of the Flutter project (macOS / Linux): same as tool/setup.ps1.
# Usage (from anywhere):   bash tool/setup.sh [org]        e.g.  bash tool/setup.sh com.lucas
set -euo pipefail
cd "$(dirname "$0")/.."
ORG="${1:-com.lucas}"
command -v flutter >/dev/null || { echo "Flutter not found on the PATH: https://docs.flutter.dev/get-started/install"; exit 1; }

bak=.setup_backup
rm -rf "$bak" && mkdir "$bak"
cp -R pubspec.yaml analysis_options.yaml lib test "$bak"/
flutter create --platforms=android,ios --org "$ORG" --project-name caliper_app .
cp "$bak/pubspec.yaml" pubspec.yaml
cp "$bak/analysis_options.yaml" analysis_options.yaml
rm -rf lib test && cp -R "$bak/lib" lib && cp -R "$bak/test" test
rm -rf "$bak"

manifest=android/app/src/main/AndroidManifest.xml
if ! grep -q BLUETOOTH_SCAN "$manifest"; then
  perms='    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />\n    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />\n    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" android:maxSdkVersion="30" />\n    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" />\n    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />\n    <uses-feature android:name="android.hardware.bluetooth_le" android:required="true" />\n'
  perl -0pi -e "s|(\\s*<application)|\\n$perms\$1|" "$manifest"
  echo "Android manifest: Bluetooth permissions added"
fi

plist=ios/Runner/Info.plist
if ! grep -q NSBluetoothAlwaysUsageDescription "$plist"; then
  perl -0pi -e "s|(</dict>\\s*</plist>)|\\t<key>NSBluetoothAlwaysUsageDescription</key>\\n\\t<string>L'application se connecte a votre Caliper par Bluetooth pour afficher et envoyer des mesures.</string>\\n\$1|" "$plist"
  echo "iOS Info.plist: Bluetooth usage description added"
fi
# camera + photo library (photo -> DXF feature, image_picker)
if ! grep -q NSCameraUsageDescription "$plist"; then
  perl -0pi -e "s|(</dict>\\s*</plist>)|\\t<key>NSCameraUsageDescription</key>\\n\\t<string>La camera sert a photographier une plaque pour en faire un plan DXF.</string>\\n\\t<key>NSPhotoLibraryUsageDescription</key>\\n\\t<string>Choisir la photo d'une plaque pour en faire un plan DXF.</string>\\n\$1|" "$plist"
  echo "iOS Info.plist: camera / photo library usage descriptions added"
fi

flutter pub get
echo "Done. Check with: flutter analyze && flutter test"
