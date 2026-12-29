# Copies the library of the phone (the projects, their chats, their photos) to private/library, to look at what was sent.
# Read only on the phone. Works with the debug build (run-as). private/ is not in git.
param([string]$Device = "R5CX635ACJZ")
$ErrorActionPreference = "Stop"
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$pkg = "com.lucas.caliper_app"
$out = Join-Path $PSScriptRoot "..\private\library"
New-Item -ItemType Directory -Force (Join-Path $out "photos") | Out-Null

function Get-PhoneFile([string]$path, [string]$to) {
  # exec-out keeps the bytes as they are (shell would change line ends)
  $p = Start-Process -FilePath $adb -ArgumentList "-s $Device exec-out run-as $pkg cat $path" `
    -RedirectStandardOutput $to -NoNewWindow -Wait -PassThru
  if ($p.ExitCode -ne 0) { throw "lecture impossible : $path" }
}

# the projects are in the preferences, as JSON
$xml = Join-Path $out "prefs.xml"
Get-PhoneFile "shared_prefs/FlutterSharedPreferences.xml" $xml
[xml]$doc = Get-Content $xml -Raw -Encoding UTF8
$raw = ($doc.map.string | Where-Object { $_.name -eq "flutter.box_projects" }).'#text'
if ($raw) {
  # a list of strings: a fixed prefix, "!", then a JSON list whose items are the projects as JSON text
  $list = $raw.Substring($raw.IndexOf("!") + 1) | ConvertFrom-Json
  $projects = @($list | ForEach-Object { $_ | ConvertFrom-Json })
  $projects | ConvertTo-Json -Depth 20 | Out-File (Join-Path $out "projects.json") -Encoding utf8
  Write-Output "$(@($projects).Count) projets"
}
Remove-Item $xml

# the photos sent with the messages
$names = & $adb -s $Device shell run-as $pkg ls app_flutter/cad | Where-Object { $_ -match "_photo_.*\.jpg$" }
foreach ($n in $names) {
  $n = $n.Trim()
  $dest = Join-Path $out "photos\$n"
  if (-not (Test-Path $dest)) { Get-PhoneFile "app_flutter/cad/$n" $dest }
}
Write-Output "$(@($names).Count) photos"
