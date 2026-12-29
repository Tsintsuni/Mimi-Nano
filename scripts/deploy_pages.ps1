# Build, verify and publish Mimi Nano to GitHub Pages (orphan gh-pages branch).
# Only the static PWA in build/web is published; source code stays in main.
# ROMs, core sources, save files and build logs are never published.
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts/deploy_pages.ps1
#   powershell -ExecutionPolicy Bypass -File scripts/deploy_pages.ps1 -SkipExport
param(
	[switch]$SkipExport,
	[switch]$NoPush,
	[switch]$AllowDirty
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if (-not $AllowDirty) {
	$dirty = git status --porcelain
	if ($dirty) { throw "working tree is dirty; commit first so /source matches the deployed PWA (or pass -AllowDirty)" }
}

$remote = (git remote get-url origin).Trim()
if ($remote -notmatch 'github\.com[:/]([^/]+)/([^/.]+)(\.git)?$') {
	throw "origin remote is not a GitHub repository URL: $remote"
}
$owner = $Matches[1]
$repo = $Matches[2]

if (-not $SkipExport) {
	& powershell -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "export_web.ps1")
	if ($LASTEXITCODE -ne 0) { throw "export_web.ps1 failed" }
}

$webDir = Join-Path $root "build\web"
if (-not (Test-Path (Join-Path $webDir "index.html"))) { throw "missing build/web/index.html" }

# Refresh the corresponding-source archive from the committed tree and the
# pinned core checkouts, and publish it under /source/ with version.json.
$sourceDir = Join-Path $root "build\source"
if (Test-Path $sourceDir) { Remove-Item -Recurse -Force $sourceDir }
New-Item -ItemType Directory -Force -Path $sourceDir | Out-Null
$wslRoot = "/mnt/" + ((Split-Path $root -Qualifier).TrimEnd(':').ToLower()) + ((Split-Path $root -NoQualifier) -replace '\\','/')
& wsl -d Ubuntu -- bash "$wslRoot/scripts/make_source_bundle.sh" HEAD "$wslRoot/build/source"
if ($LASTEXITCODE -ne 0) { throw "make_source_bundle.sh failed" }
$bundle = Get-ChildItem $sourceDir -Filter "mimi-nano-source-*.tar.gz" | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $bundle) { throw "source bundle missing" }
$pubSource = Join-Path $webDir "source"
if (Test-Path $pubSource) { Remove-Item -Recurse -Force $pubSource }
New-Item -ItemType Directory -Force -Path $pubSource | Out-Null
Copy-Item $bundle.FullName (Join-Path $pubSource $bundle.Name)
Copy-Item (Join-Path $sourceDir "version.json") (Join-Path $webDir "version.json")
$commit = (git rev-parse HEAD).Trim()
$version = @{ commit = $commit; short = (git rev-parse --short=12 HEAD).Trim(); source = "source/$($bundle.Name)" } | ConvertTo-Json -Compress
Set-Content -Path (Join-Path $webDir "version.json") -Value $version -Encoding ascii -NoNewline
Set-Content -Path (Join-Path $webDir ".nojekyll") -Value "" -Encoding ascii -NoNewline

# Safety checks: never publish ROMs, archives, test fixtures or core source.
$forbidden = @('\.nes$','\.unf$','\.sfc$','\.smc$','\.gb$','\.gbc$','\.gba$','\.zip$','\.7z$','\.rar$','\.sav$','\.srm$','\.state$','\.png\.tmp$','\.log$')
$all = Get-ChildItem $webDir -Recurse -File
$bad = @($all | Where-Object { $n = $_.FullName; ($forbidden | Where-Object { $n -match $_ }) })
if ($bad.Count -gt 0) { throw ("forbidden files in build/web: " + (($bad | ForEach-Object { $_.FullName }) -join ", ")) }
foreach ($req in @("index.html","index.js","index.wasm","index.pck","index.service.worker.js","index.manifest.json","mimi_bridge.js","mimi_worker.js","licenses.html","version.json",".nojekyll","source/$($bundle.Name)")) {
	if (-not (Test-Path (Join-Path $webDir $req))) { throw "build/web missing $req" }
}
foreach ($core in @("nestopia","snes9x","mgba","gambatte")) {
	foreach ($ext in @("js","wasm")) {
		$p = Join-Path $webDir "cores\$core.$ext"
		if (-not (Test-Path $p)) { throw "missing core module $core.$ext" }
	}
}
if ($all.Count -gt 200) { throw "unexpected file count in build/web: $($all.Count)" }
if (-not (Select-String -Path (Join-Path $webDir "index.html") -Pattern 'lang="es-MX"' -Quiet)) { throw "index.html lang is not es-MX" }
Write-Host "[deploy] verified $($all.Count) files, $(($all | Measure-Object Length -Sum).Sum) bytes, 0 forbidden files"

if (-not $NoPush) {
	$env:GIT_TERMINAL_PROMPT = "0"
	# The source archive is built from HEAD; make sure that commit is on main
	# so /source/ is reproducible from the public repository.
	git push "$remote" "HEAD:refs/heads/main"
	if ($LASTEXITCODE -ne 0) { throw "git push main failed" }
}
# Publish ONLY build/web on an orphan gh-pages branch (one commit per deploy).
$stage = Join-Path $root "build\pages-stage"
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force -Path $stage | Out-Null
Copy-Item -Path (Join-Path $webDir "*") -Destination $stage -Recurse -Force
Copy-Item -Path (Join-Path $webDir ".nojekyll") -Destination (Join-Path $stage ".nojekyll") -Force
Push-Location $stage
try {
	git init -q -b gh-pages
	git config user.name (git -C $root config user.name)
	git config user.email (git -C $root config user.email)
	git add -A
	git commit -q -m "Deploy Mimi Nano $commit to GitHub Pages"
	if (-not $NoPush) {
		$env:GIT_TERMINAL_PROMPT = "0"
		git push --force "$remote" "HEAD:refs/heads/gh-pages"
		if ($LASTEXITCODE -ne 0) { throw "git push gh-pages failed" }
	}
} finally {
	Pop-Location
}
$pagesUrl = "https://$($owner.ToLower()).github.io/$repo/"
Write-Host "[deploy] published $pagesUrl (repo $owner/$repo, commit $commit)"
