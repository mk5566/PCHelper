[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$findings = [System.Collections.Generic.List[string]]::new()

function Invoke-GitRead {
    param(
        [string]$Check,
        [string[]]$Arguments,
        [int[]]$SuccessCodes = @(0)
    )

    try {
        $git = (Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        # Windows PowerShell can surface native stderr as an error even when Git exits 0.
        $ErrorActionPreference = 'Continue'
        $PSNativeCommandUseErrorActionPreference = $false
        $global:LASTEXITCODE = $null
        $output = @(& $git --no-optional-locks -c core.fsmonitor=false -C $projectRoot @Arguments 2>$null)
        $exitCode = $LASTEXITCODE
        if ($null -eq $exitCode) {
            $findings.Add("${Check}: Git did not return an exit code.")
            return
        }
        if ($exitCode -notin $SuccessCodes) {
            $findings.Add("${Check}: Git exited with code $exitCode.")
            return
        }
        $output
    } catch {
        $findings.Add("${Check}: Git could not complete the check.")
    }
}

function ConvertFrom-GitPaths {
    param([string[]]$Output)

    ($Output -join "`n") -split '\x00' | Where-Object { $_ -ne '' }
}

$trackedPaths = @(ConvertFrom-GitPaths (Invoke-GitRead 'Index paths' @('ls-files', '-z')))
$untrackedPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
foreach ($path in (ConvertFrom-GitPaths (Invoke-GitRead 'Untracked paths' @('ls-files', '--others', '--exclude-standard', '-z')))) {
    [void]$untrackedPaths.Add($path)
}

foreach ($path in ($trackedPaths + @($untrackedPaths) | Sort-Object -Unique)) {
    $localEnvironmentFile = $path -match '(^|/)\.env($|\.)' -and $path -notmatch '(^|/)\.env\.example$'
    if ($localEnvironmentFile -or $path -match '(^|/)(credentials|secrets)/|\.(pem|key|p12|pfx|kdbx)$') {
        $findings.Add("Sensitive file path: $path")
    }
}

$token = 'gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{20,}|AIza[A-Za-z0-9_-]{20,}|xai-[A-Za-z0-9_-]{20,}'
$secretPattern = "(^|[^[:alnum:]_-])($token)([^[:alnum:]_-]|$)|-----BEGIN[[:space:]].*PRIVATE[[:space:]]KEY-----"
# The account segment excludes angle-bracket/percent placeholders and regex character classes.
$userPathPattern = '[Cc]:[/\\]+[Uu][Ss][Ee][Rr][Ss][/\\]+[^][/\\<>%:*?|]+[/\\]+'

foreach ($check in @(
    @{ Name = 'Secret marker'; Pattern = $secretPattern },
    @{ Name = 'Literal Windows user path'; Pattern = $userPathPattern }
)) {
    $grepOptions = @('-IlzE', '-e', $check.Pattern)
    $indexMatches = ConvertFrom-GitPaths (Invoke-GitRead "Index $($check.Name) scan" (@('grep', '--cached') + $grepOptions) @(0, 1))
    foreach ($path in $indexMatches) {
        $findings.Add("$($check.Name) in index: $path")
    }

    if ($untrackedPaths.Count -gt 0) {
        $worktreeMatches = ConvertFrom-GitPaths (Invoke-GitRead "Untracked $($check.Name) scan" (@('grep', '--untracked', '--exclude-standard') + $grepOptions) @(0, 1))
        foreach ($path in $worktreeMatches) {
            if ($untrackedPaths.Contains($path)) {
                $findings.Add("$($check.Name) in untracked file: $path")
            }
        }
    }
}

$handoff = 'CONTINUE_HERE.md'
$maximumLines = 150
$indexedHandoff = @(Invoke-GitRead 'Index handoff length' @('show', ":$handoff"))
if ($indexedHandoff.Count -gt $maximumLines) {
    $findings.Add("Index $handoff has $($indexedHandoff.Count) lines. Maximum is $maximumLines.")
}
try {
    $workingHandoff = @(Get-Content -LiteralPath (Join-Path $projectRoot $handoff) -Encoding UTF8)
    if ($workingHandoff.Count -gt $maximumLines) {
        $findings.Add("Working $handoff has $($workingHandoff.Count) lines. Maximum is $maximumLines.")
    }
} catch {
    $findings.Add("Could not read working $handoff.")
}

$null = Invoke-GitRead 'Staged whitespace check' @('diff', '--cached', '--check', '--no-ext-diff')

try {
    & (Join-Path $PSScriptRoot 'Test-SkillReferences.ps1')
} catch {
    $findings.Add('Skill reference check failed. See the findings above.')
}

if ($findings.Count -gt 0) {
    $findings | ForEach-Object { Write-Error $_ -ErrorAction Continue }
    throw "Repository safety preflight failed with $($findings.Count) finding(s)."
}

Write-Host 'Repository safety preflight passed.'
