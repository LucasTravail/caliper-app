# Builds and installs the app on the phone WITHOUT losing the library (projects, gears, plates, photos, 3D files).
#   powershell -ExecutionPolicy Bypass -File tool\install_apk.ps1            (build + backup + install)
#   powershell -ExecutionPolicy Bypass -File tool\install_apk.ps1 -NoBuild   (install the last build)
#   powershell -ExecutionPolicy Bypass -File tool\install_apk.ps1 -Restore private\backups\<file>.tar
#
# 1. A backup of the app data is always taken first (private\backups\, not in git).
# 2. The APK must be signed with the shared key (private\signing\, copied once on each PC): Android refuses to
#    update an app signed with another key, and the only way out would be to uninstall it, which erases the library.
#    This script never uninstalls.
param(
  [string]$Device = "R5CX635ACJZ",
  [switch]$NoBuild,
  [string]$Restore
)
$ErrorActionPreference = "Stop"
Set-Location (Split-Path -Parent $PSScriptRoot)
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$pkg = "com.lucas.caliper_app"
$apk = "build\app\outputs\flutter-apk\app-debug.apk"
$backups = "private\backups"
New-Item -ItemType Directory -Force $backups | Out-Null

function Test-Installed { (& $adb -s $Device shell pm list packages --user 0 $pkg) -match "package:$pkg$" }

function Backup-Library {
  if (-not (Test-Installed)) { Write-Output "App absente du telephone : rien a sauvegarder"; return $null }
  $file = Join-Path $backups ("library_" + (Get-Date -Format "yyyy-MM-dd_HH-mm-ss") + ".tar")
  # exec-out keeps the bytes as they are; run-as works because the app is a debug build
  $p = Start-Process -FilePath $adb -NoNewWindow -Wait -PassThru -RedirectStandardOutput $file `
    -ArgumentList "-s $Device exec-out run-as $pkg tar cf - shared_prefs app_flutter databases files"
  if ($p.ExitCode -ne 0 -or (Get-Item $file).Length -lt 10240) { throw "Sauvegarde impossible ($file)" }
  Write-Output ("Bibliotheque sauvegardee : $file ({0:N0} Mo)" -f ((Get-Item $file).Length / 1MB))
  return $file
}

function Restore-Library([string]$file) {
  if (-not (Test-Path $file)) { throw "Fichier introuvable : $file" }
  & $adb -s $Device shell am force-stop $pkg
  & $adb -s $Device push $file /data/local/tmp/caliper_library.tar | Out-Null
  & $adb -s $Device shell chmod 644 /data/local/tmp/caliper_library.tar
  & $adb -s $Device shell run-as $pkg tar xf /data/local/tmp/caliper_library.tar
  if ($LASTEXITCODE -ne 0) { throw "Restauration impossible" }
  & $adb -s $Device shell rm /data/local/tmp/caliper_library.tar
  Write-Output "Bibliotheque restauree depuis $file"
}

if ($Restore) { Restore-Library $Restore; exit 0 }

if (-not (Test-Path "private\signing\signing.properties")) {
  throw @"
Cle commune absente (private\signing\). Copier ce dossier depuis l'autre PC (ou depuis
OneDrive - LOSUD\Caliper-prive\signing) AVANT de construire : sans elle, l'APK est signe avec la cle
propre a ce PC et le telephone refusera la mise a jour.
"@
}

if (-not $NoBuild) {
  if (-not (Test-Path "private\cad.json")) { throw "private\cad.json absent (adresse + jeton du serveur CAO)" }
  flutter build apk --debug --dart-define-from-file=private/cad.json
  if ($LASTEXITCODE -ne 0) { throw "Echec de la construction" }
}

$saved = Backup-Library
$out = & $adb -s $Device install -r $apk 2>&1 | Out-String
Write-Output $out.Trim()
if ($out -match "INSTALL_FAILED_UPDATE_INCOMPATIBLE|signatures do not match") {
  throw @"
Le telephone refuse : l'APK n'est pas signe avec la meme cle que l'app installee.
NE PAS desinstaller. Verifier que private\signing\ est bien la copie de l'autre PC.
Sauvegarde : $saved
"@
}
if ($out -notmatch "Success") { throw "Installation echouee (la bibliotheque n'a pas ete touchee)" }
Write-Output "Mise a jour faite, bibliotheque conservee."
