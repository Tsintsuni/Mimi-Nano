# Export Mimi Nano to build/web (Web/PWA) and run post_export.
# Usage: powershell -ExecutionPolicy Bypass -File scripts/export_web.ps1 [-AllowMissingCores]
param(
	[switch]$AllowMissingCores
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$godot = "E:\Godot\Godot_v4.8-stable_win64_console.exe"
if (-not (Test-Path $godot)) {
	Write-Error "Godot 4.8 console binary not found at $godot (see AGENTS.md section 4)"
}
Write-Host "[export] importing project"
& $godot --headless --path "$root" --import
if ($LASTEXITCODE -ne 0) { throw "godot --import failed with exit code $LASTEXITCODE" }

Write-Host "[export] exporting Web release"
if (Test-Path "$root\build\web") {
	# Keep build/web clean so stale files cannot leak into the export.
	Remove-Item -Recurse -Force "$root\build\web"
}
New-Item -ItemType Directory -Force -Path "$root\build\web" | Out-Null
& $godot --headless --path "$root" --export-release "Web" "build\web\index.html"
if ($LASTEXITCODE -ne 0) { throw "godot --export-release failed with exit code $LASTEXITCODE" }

$postArgs = @("scripts/post_export.mjs")
if ($AllowMissingCores) { $postArgs += "--allow-missing-cores" }
Write-Host "[export] post-processing"
& node @postArgs
if ($LASTEXITCODE -ne 0) { throw "post_export.mjs failed with exit code $LASTEXITCODE" }

Write-Host "[export] done: build/web"
Get-ChildItem "$root\build\web" -File | Select-Object Name, Length | Format-Table -AutoSize
