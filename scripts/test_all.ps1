# Run every Mimi Nano test suite sequentially (shared user://, ports, build/).
# Stops on the first failure and prints one-line summaries.
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1 -IncludeCaptures
#   powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1 -SkipE2E
#   powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1 -Phone
# Prerequisites: scripts\export_web.ps1 ran (build/web) and scripts/build_cores.sh
# built the four modules (build/cores). Local ROM fixtures live in build/test_roms
# (synthetic GB is generated below; NES/SNES/GBA fixtures are optional and
# make the core suites SKIP instead of fail when missing).
param(
	[switch]$SkipE2E,
	[switch]$IncludeCaptures,
	[switch]$Phone
)
# Native tools (godot, node, adb) write progress/warnings to stderr; Windows
# PowerShell 5 treats redirected stderr as a terminating error under "Stop".
# Run with "Continue" and check every $LASTEXITCODE / summary line explicitly.
$ErrorActionPreference = "Continue"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$godot = "E:\Godot\Godot_v4.8-stable_win64_console.exe"
if (-not (Test-Path $godot)) { Write-Host "ERROR: Godot 4.8 console binary not found at $godot"; exit 1 }
if (-not (Test-Path "$root\build\web\index.html")) { Write-Host "ERROR: build/web missing; run scripts\export_web.ps1 first"; exit 1 }
if (-not (Test-Path "$root\build\cores\gambatte.wasm")) { Write-Host "ERROR: build/cores missing; run scripts\build_cores.sh all in WSL first"; exit 1 }

$script:results = @()
$script:failed = 0

function Stop-Suite([string]$label, [int]$code) {
	$script:results += "FAIL $label (exit $code)"
	$script:failed += 1
	Write-Host "STOPPED: $label failed (exit $code)"
	$script:results | ForEach-Object { Write-Host $_ }
	exit 1
}

function Run-Suite([string]$label, [scriptblock]$body) {
	Write-Host "=== $label ==="
	$global:LASTEXITCODE = 0
	& $body
	$code = $LASTEXITCODE
	if ($code -ne 0) { Stop-Suite $label $code }
	$script:results += "PASS $label"
}

Run-Suite "godot --import" {
	& $godot --headless --path "$root" --import *> $null
}
Run-Suite "headless run_tests.gd" {
	$out = & $godot --headless --path "$root" -s tests/run_tests.gd 2>&1 | ForEach-Object { "$_" }
	$filtered = $out | Where-Object { $_ -match '^(PASS|FAIL) run_tests|^FAIL:' }
	$filtered | ForEach-Object { Write-Host $_ }
	if (-not ($filtered | Where-Object { $_ -match '^PASS run_tests' })) { $global:LASTEXITCODE = 1 }
	if ($filtered | Where-Object { $_ -match '^FAIL:' }) { $global:LASTEXITCODE = 1 }
}
Run-Suite "node make_gb_rom.mjs" {
	& node tests/web/node/make_gb_rom.mjs
}
Run-Suite "node rtc_test.mjs" {
	$out = & node tests/web/node/rtc_test.mjs 2>&1 | ForEach-Object { "$_" }
	$out | Where-Object { $_ -match '^(PASS|FAIL) rtc|^  FAIL|^\[rtc\] [0-9]' } | ForEach-Object { Write-Host $_ }
	if (-not ($out | Where-Object { $_ -match '^\[rtc\] [0-9]+ passed, 0 failed' })) { $global:LASTEXITCODE = 1 }
}
Run-Suite "node cheat_test.mjs" {
	$out = & node tests/web/node/cheat_test.mjs 2>&1 | ForEach-Object { "$_" }
	$out | Where-Object { $_ -match '^\[cheat\] [0-9]|^  FAIL' } | ForEach-Object { Write-Host $_ }
	if (-not ($out | Where-Object { $_ -match '^\[cheat\] [0-9]+ passed, 0 failed' })) { $global:LASTEXITCODE = 1 }
}
Run-Suite "node flash_metric.mjs" {
	$out = & node tests/web/node/flash_metric.mjs 2>&1 | ForEach-Object { "$_" }
	$out | Where-Object { $_ -match '^(PASS|FAIL) flash_metric|^  FAIL' } | ForEach-Object { Write-Host $_ }
	if (-not ($out | Where-Object { $_ -match '^PASS flash_metric' })) { $global:LASTEXITCODE = 1 }
}
$romDir = Join-Path $root "build\test_roms"
$roms = @("snes_test.sfc", "nes_test.nes", "gba_test.gba")
$allPresent = $true
foreach ($r in $roms) { if (-not (Test-Path (Join-Path $romDir $r))) { $allPresent = $false } }
Run-Suite "node core smoke (run_all)" {
	if ($allPresent) {
		& node tests/web/node/run_all.mjs --require-all 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^\[run_all\]' } | ForEach-Object { Write-Host $_ }
	} else {
		Write-Host "  NOTE: local NES/SNES/GBA fixtures missing in build/test_roms; non-GB cores will SKIP"
		& node tests/web/node/run_all.mjs 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^\[run_all\]' } | ForEach-Object { Write-Host $_ }
	}
}
if (-not $SkipE2E) {
	$e2e = @(
		"tests/e2e/pwa_smoke.mjs",
		"tests/e2e/slice_gb.mjs",
		"tests/e2e/library_flow.mjs",
		"tests/e2e/touch_flow.mjs",
		"tests/e2e/android_polish.mjs",
		"tests/e2e/error_flows.mjs",
		"tests/e2e/stress.mjs",
		"tests/e2e/media_settings.mjs",
		"tests/e2e/settings_touch.mjs",
		"tests/e2e/flash_guard.mjs",
		"tests/e2e/save_backup.mjs",
		"tests/e2e/responsive_flow.mjs",
		"tests/e2e/touch_home.mjs",
		"tests/e2e/transport_flow.mjs",
		"tests/e2e/features_flow.mjs",
		"tests/e2e/library_portability.mjs",
		"tests/e2e/ui_redraw.mjs",
		"tests/e2e/cheats_flow.mjs"
	)
	if ($allPresent) { $e2e += "tests/e2e/core_matrix.mjs" } else { Write-Host "  NOTE: core_matrix.mjs skipped (missing ROM fixtures)" }
	foreach ($script in $e2e) {
		Run-Suite "node $script" {
			$scriptArgs = $script.Split(" ")
			if ($allPresent -and $script -like "*core_matrix*") { $scriptArgs += "--require-all" }
			& node @scriptArgs 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^(PASS|FAIL|SKIP|  FAIL)' } | ForEach-Object { Write-Host $_ }
		}
	}
	if ($IncludeCaptures) {
		Run-Suite "node tests/e2e/captures.mjs" {
			& node tests/e2e/captures.mjs 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^(PASS|FAIL|captures)' } | ForEach-Object { Write-Host $_ }
		}
	}
}
if ($Phone) {
	Run-Suite "node tests/e2e/phone_matrix.mjs (real phone via adb forward tcp:9222)" {
		& node tests/e2e/phone_matrix.mjs 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^(PASS|FAIL|  FAIL|  device:|  viewport)' } | ForEach-Object { Write-Host $_ }
	}
}

Write-Host ""
Write-Host "=== SUMMARY ==="
$script:results | ForEach-Object { Write-Host $_ }
if ($script:failed -gt 0) { exit 1 }
Write-Host "ALL SUITES PASSED"
exit 0
