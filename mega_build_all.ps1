# mega_build_all.ps1 - All-in-one: build, check in, start.
#
#   1. BUILD  - runs full_rebuild.ps1 (clean .venv, packages, tests, data check,
#               dist\MegaTicketLab.exe, smoke test). Stops here if it fails.
#   2. GIT    - commits all changes and pushes the current branch to GitHub.
#               With no -Commit message it shows the changes and asks for one
#               (press Enter to skip).
#   3. START  - starts the app with start_app.ps1 and opens the browser.
#
# Run from the project root:
#   powershell -ExecutionPolicy Bypass -File .\mega_build_all.ps1
#
# Examples:
#   .\mega_build_all.ps1 -Commit "Add new feature"      # build, commit + push, start
#   .\mega_build_all.ps1 -NoGit -Exe                    # build, start the exe
#   .\mega_build_all.ps1 -SkipBuild -Commit "Docs"      # just commit + push, then start
#   .\mega_build_all.ps1 -NoStart                       # build and check in only
#
# Options:
#   -SkipBuild       skip step 1
#   -SkipTests       build without running the tests (passed to full_rebuild.ps1)
#   -Commit "text"   commit message; no question asked
#   -NoGit           skip step 2
#   -NoPush          commit but don't push
#   -NoStart         skip step 3
#   -Exe             step 3 starts dist\MegaTicketLab.exe instead of run.py
#
# Everything shown is also saved to mega_build_all.log (not committed: *.log).

param(
    [switch]$SkipBuild,
    [switch]$SkipTests,
    [string]$Commit = "",
    [switch]$NoGit,
    [switch]$NoPush,
    [switch]$NoStart,
    [switch]$Exe
)

$ErrorActionPreference = "Stop"
Set-Location -Path $PSScriptRoot
$started = Get-Date

function Banner($text) { Write-Host "`n##############################################" -ForegroundColor Magenta
                         Write-Host "##  $text" -ForegroundColor Magenta
                         Write-Host "##############################################" -ForegroundColor Magenta }
function Ok($text)   { Write-Host "   $text" -ForegroundColor Green }
function Warn($text) { Write-Host "   WARNING: $text" -ForegroundColor Yellow }
function Fail($text) {
    Write-Host "`nFAILED: $text" -ForegroundColor Red
    try { Stop-Transcript | Out-Null } catch { }
    exit 1
}

# git writes normal progress to stderr; don't let PowerShell 5.1 treat it as an error.
function Invoke-Git([string[]]$argList) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $out = & git @argList 2>&1 | ForEach-Object { "$_" }
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
    return @{ code = $code; out = @($out) }
}

try { Start-Transcript -Path (Join-Path $PSScriptRoot "mega_build_all.log") -Force | Out-Null } catch { }

Write-Host "==============================================" -ForegroundColor Cyan
Write-Host "  Mega Ticket Lab - BUILD, CHECK IN, START" -ForegroundColor Cyan
Write-Host "  $PSScriptRoot" -ForegroundColor Cyan
Write-Host "==============================================" -ForegroundColor Cyan

foreach ($f in @("full_rebuild.ps1", "start_app.ps1")) {
    if (-not (Test-Path (Join-Path $PSScriptRoot $f))) { Fail "$f not found next to this script." }
}

# =================================================================== 1. BUILD
if ($SkipBuild) {
    Banner "1/3  BUILD - skipped (-SkipBuild)"
} else {
    Banner "1/3  BUILD (full_rebuild.ps1)"
    $buildArgs = @{}
    if ($SkipTests) { $buildArgs["SkipTests"] = $true }
    $global:LASTEXITCODE = 0
    & (Join-Path $PSScriptRoot "full_rebuild.ps1") @buildArgs
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) {
        Fail "the build failed (see the messages above). Nothing was committed or started."
    }
    Set-Location -Path $PSScriptRoot
}

# ===================================================================== 2. GIT
if ($NoGit) {
    Banner "2/3  CHECK IN - skipped (-NoGit)"
} elseif (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Banner "2/3  CHECK IN"
    Warn "git is not installed or not on PATH - skipping the check-in."
} elseif (-not (Test-Path (Join-Path $PSScriptRoot ".git"))) {
    Banner "2/3  CHECK IN"
    Warn "this folder is not a git repository - skipping the check-in."
} else {
    Banner "2/3  CHECK IN (git)"
    $branch = ((Invoke-Git @("branch", "--show-current")).out -join "").Trim()
    Ok "Branch: $branch"
    $status = (Invoke-Git @("status", "--porcelain")).out | Where-Object { $_ }
    if (-not $status) {
        Ok "Nothing to commit - working tree is clean."
    } else {
        Write-Host "   Changes:" -ForegroundColor Cyan
        $status | Select-Object -First 30 | ForEach-Object { Write-Host "     $_" }
        if (@($status).Count -gt 30) { Write-Host "     ... and $(@($status).Count - 30) more" }

        $message = $Commit
        if (-not $message) {
            $message = Read-Host "`n   Commit message (press Enter to skip the check-in)"
        }
        if (-not $message.Trim()) {
            Warn "No message given - changes left uncommitted."
        } else {
            $r = Invoke-Git @("add", "-A")
            if ($r.code -ne 0) { Fail "git add failed:`n$($r.out -join "`n")" }
            $r = Invoke-Git @("commit", "-m", $message)
            if ($r.code -ne 0) { Fail "git commit failed:`n$($r.out -join "`n")" }
            $sha = ((Invoke-Git @("rev-parse", "--short", "HEAD")).out -join "").Trim()
            Ok "Committed $sha  `"$message`""
        }
    }

    if ($NoPush) {
        Ok "Push skipped (-NoPush)."
    } elseif ($branch) {
        $ahead = ((Invoke-Git @("rev-list", "--count", "@{u}..HEAD")).out -join "").Trim()
        if ($ahead -eq "0") {
            Ok "GitHub already has everything on '$branch'."
        } else {
            Ok "Pushing '$branch' to origin..."
            $r = Invoke-Git @("push", "-u", "origin", $branch)
            $r.out | ForEach-Object { Write-Host "     $_" }
            if ($r.code -ne 0) {
                Warn "push failed - your commit is safe locally. Fix the problem above, then run: git push origin $branch"
            } else {
                Ok "Pushed. Open a pull request to merge into main:"
                $url = ((Invoke-Git @("remote", "get-url", "origin")).out -join "").Trim() -replace "\.git$", ""
                if ($url -match "github\.com") { Ok "$url/compare/main...$branch" }
            }
        }
    }
}

# =================================================================== 3. START
$elapsed = [math]::Round(((Get-Date) - $started).TotalSeconds)
if ($NoStart) {
    Banner "3/3  START - skipped (-NoStart)"
    Write-Host "`nDone in $elapsed s." -ForegroundColor Green
    try { Stop-Transcript | Out-Null } catch { }
    exit 0
}

Banner "3/3  START (start_app.ps1)"
Write-Host "   Build and check-in finished in $elapsed s." -ForegroundColor Green
try { Stop-Transcript | Out-Null } catch { }   # the app's own request log isn't kept

$startArgs = @{}
if ($Exe) { $startArgs["Exe"] = $true }
& (Join-Path $PSScriptRoot "start_app.ps1") @startArgs
