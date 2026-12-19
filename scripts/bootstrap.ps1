# Survive the Lab - one-time setup on a fresh clone (PowerShell).
#   ./scripts/bootstrap.ps1
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

Write-Host "Installing pinned tools (rokit)..."
rokit install

Write-Host "Installing Wally packages..."
wally install

Write-Host "Quick verify (format, lint, tests, build)..."
lune run verify --quick
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host ""
Write-Host "Ready. Next: 'rojo serve', then connect the Rojo plugin in Studio and press Play."
