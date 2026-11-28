# One-time setup of the Flutter project (Windows): generates the android/ and ios/ folders that `flutter create` makes,
# without touching our pubspec.yaml / lib/, then adds the Bluetooth permissions and fetches the packages.
# Usage (from the repository root):   powershell -ExecutionPolicy Bypass -File tool\setup.ps1
# Needs Flutter on the PATH (https://docs.flutter.dev/get-started/install/windows). iOS builds also need a Mac with Xcode.
param(
    [string]$Org = "com.lucas"
)
$ErrorActionPreference = "Stop"
Set-Location (Split-Path -Parent $PSScriptRoot)

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Write-Error "Flutter not found on the PATH. Install it first: https://docs.flutter.dev/get-started/install/windows"
}

# flutter create must not overwrite our files: keep a copy and restore it afterwards
$bak = ".setup_backup"
if (Test-Path $bak) { Remove-Item $bak -Recurse -Force }
New-Item -ItemType Directory $bak | Out-Null
Copy-Item pubspec.yaml "$bak\pubspec.yaml"
Copy-Item lib "$bak\lib" -Recurse
Copy-Item test "$bak\test" -Recurse
Copy-Item analysis_options.yaml "$bak\analysis_options.yaml"

flutter create --platforms=android,ios --org $Org --project-name caliper_app .

Copy-Item "$bak\pubspec.yaml" pubspec.yaml -Force
Copy-Item "$bak\analysis_options.yaml" analysis_options.yaml -Force
Remove-Item lib -Recurse -Force
Copy-Item "$bak\lib" lib -Recurse
Remove-Item test -Recurse -Force
Copy-Item "$bak\test" test -Recurse
Remove-Item $bak -Recurse -Force

# ---- Android: Bluetooth permissions (API 31+ use the new ones, older versions need the legacy ones + location) ----
$manifest = "android\app\src\main\AndroidManifest.xml"
$text = Get-Content $manifest -Raw
if ($text -notmatch "BLUETOOTH_SCAN") {
    $perms = @'
    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" />
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
    <uses-feature android:name="android.hardware.bluetooth_le" android:required="true" />

'@
    $text = $text -replace "(\s*<application)", ("`r`n" + $perms + '$1')
    Set-Content $manifest $text -NoNewline
    Write-Host "Android manifest: Bluetooth permissions added"
}

# ---- iOS: usage description (the app is refused at runtime without it) ----
$plist = "ios\Runner\Info.plist"
$ptext = Get-Content $plist -Raw
if ($ptext -notmatch "NSBluetoothAlwaysUsageDescription") {
    $entry = "`t<key>NSBluetoothAlwaysUsageDescription</key>`r`n`t<string>L'application se connecte a votre Caliper par Bluetooth pour afficher et envoyer des mesures.</string>`r`n"
    $ptext = $ptext -replace "(</dict>\s*</plist>)", ($entry + '$1')
    Set-Content $plist $ptext -NoNewline
    Write-Host "iOS Info.plist: Bluetooth usage description added"
}
# camera + photo library (photo -> DXF feature, image_picker)
$ptext = Get-Content $plist -Raw
if ($ptext -notmatch "NSCameraUsageDescription") {
    $entry = "`t<key>NSCameraUsageDescription</key>`r`n`t<string>La camera sert a photographier une plaque pour en faire un plan DXF.</string>`r`n`t<key>NSPhotoLibraryUsageDescription</key>`r`n`t<string>Choisir la photo d'une plaque pour en faire un plan DXF.</string>`r`n"
    $ptext = $ptext -replace "(</dict>\s*</plist>)", ($entry + '$1')
    Set-Content $plist $ptext -NoNewline
    Write-Host "iOS Info.plist: camera / photo library usage descriptions added"
}

flutter pub get
Write-Host ""
Write-Host "Done. Check with:  flutter analyze ; flutter test"
Write-Host "Run on a phone:    flutter run     (Android: USB debugging on; iOS: Mac + Xcode)"
