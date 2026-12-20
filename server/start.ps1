# Lance le serveur CAO sur ce PC (port 8765, visible sur le reseau local). Lit server\.env (jamais commite).
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $here
Get-Content "$here\.env" | ForEach-Object {
  if ($_ -match '^\s*([A-Z_]+)\s*=\s*(.*)$') { [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2].Trim('"', "'"), 'Process') }
}
& "$here\.venv\Scripts\python.exe" -m uvicorn app:app --host 0.0.0.0 --port 8765 *>> "$here\server.log"
