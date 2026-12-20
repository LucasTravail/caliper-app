# Capture l'ecran du telephone (USB, adb) dans tool\phone.png pour que Claude puisse le voir.
# Usage : powershell -File tool\phone-screen.ps1
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$serial = 'R5CX635ACJZ'
$out = Join-Path $PSScriptRoot 'phone.png'
$locked = & $adb -s $serial shell dumpsys window | Select-String 'mDreamingLockscreen=true'
if ($locked) { Write-Host 'Telephone verrouille : deverrouille-le, puis relance.'; exit 1 }
& $adb -s $serial shell screencap -p /sdcard/phone.png
& $adb -s $serial pull /sdcard/phone.png $out | Out-Null
& $adb -s $serial shell rm /sdcard/phone.png
Write-Host $out
