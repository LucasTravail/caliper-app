# Lance le banc d'essai (ce PC seulement) et ouvre la page.
$bench = Split-Path -Parent $MyInvocation.MyCommand.Path
Start-Process "http://127.0.0.1:8770"
& "$bench\..\server\.venv\Scripts\python.exe" -m uvicorn bench:app --app-dir $bench --host 127.0.0.1 --port 8770
