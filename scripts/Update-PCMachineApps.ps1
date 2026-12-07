#Requires -Version 5.1
#Requires -RunAsAdministrator
# Source for the protected PC Helper Machine App Updates task. -Register installs or refreshes its protected copy.
[CmdletBinding()]
param([switch]$Register)

$ErrorActionPreference = 'Stop'
$taskName = 'PC Helper Machine App Updates'
$installDir = Join-Path $env:ProgramFiles 'PC Helper App Updater'
$installedScript = Join-Path $installDir 'Update-PCMachineApps.ps1'
$powerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

if ($Register) {
    $existing = Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue
    if ($existing) {
        if ($existing.State -eq 'Running' -or -not (Test-Path -LiteralPath $installedScript -PathType Leaf) -or
            $existing.Actions.Execute -ne $powerShell -or $existing.Actions.Arguments -notlike "*`"$installedScript`"*") {
            throw "Cannot refresh the protected task while it is running or its action differs."
        }
        Copy-Item -LiteralPath $installedScript -Destination "$installedScript.previous" -Force
        Copy-Item -LiteralPath $PSCommandPath -Destination $installedScript -Force
    } else {
        if (Test-Path -LiteralPath $installDir) { throw "Unexpected existing directory: $installDir" }
        $null = New-Item -Path $installDir -ItemType Directory
        Copy-Item -LiteralPath $PSCommandPath -Destination $installedScript
    }
    $account = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $principal = New-ScheduledTaskPrincipal -UserId $account -LogonType Interactive -RunLevel Highest
    $trigger = New-ScheduledTaskTrigger -Weekly -WeeksInterval 1 -DaysOfWeek Monday -At '10:00'
    $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 2) `
        -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $action = New-ScheduledTaskAction -Execute $powerShell -WorkingDirectory $installDir `
        -Argument ('-NoProfile -NonInteractive -WindowStyle Hidden -File "{0}"' -f $installedScript)
    try {
        Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Principal $principal -Trigger $trigger -Settings $settings -Action $action -Force |
            Select-Object TaskName,State
    } catch {
        if ($existing) { Copy-Item -LiteralPath "$installedScript.previous" -Destination $installedScript -Force }
        throw
    }
    Get-ScheduledTaskInfo -TaskName $taskName | Select-Object NextRunTime
    return
}

if ($PSCommandPath -ne $installedScript) { throw 'Register the protected task first with -Register.' }

$env:Path = "$env:SystemRoot\System32;$env:SystemRoot;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
$scratch = Join-Path $installDir 'temp'
$env:TEMP = $env:TMP = $scratch
$null = New-Item -ItemType Directory -Path $scratch -Force
$log = Join-Path $installDir 'machine-app-updates.log'
if ((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -ge 2MB) {
    Move-Item -LiteralPath $log -Destination "$log.previous" -Force
}
$choco = Join-Path $env:ProgramData 'chocolatey\bin\choco.exe'
$appInstaller = Get-AppxPackage -Name Microsoft.DesktopAppInstaller | Select-Object -First 1
$winget = if ($appInstaller) { Join-Path $appInstaller.InstallLocation 'winget.exe' }
$noUpdate = [int]0x8A15002B
$chocoSuccessCodes = @(0, 2, 3010)
$chocoArgs = @('upgrade', '--yes', '--no-progress', '--skip-if-not-installed',
    '--source', 'https://community.chocolatey.org/api/v2/')
$wingetArgs = @('upgrade', '--exact', '--source', 'winget', '--silent', '--disable-interactivity',
    '--accept-source-agreements', '--accept-package-agreements', '--id')

function Write-MachineLog([string]$Message) {
    Add-Content -LiteralPath $log -Encoding UTF8 -Value ('{0:yyyy-MM-dd HH:mm:ss zzz} {1}' -f [DateTimeOffset]::Now, $Message)
}

function Invoke-MachineUpdate([string]$Executable, [string[]]$Arguments, [int[]]$SuccessCodes) {
    if (-not $Executable -or -not (Test-Path -LiteralPath $Executable -PathType Leaf)) {
        throw "Updater executable unavailable: $Executable"
    }
    $ErrorActionPreference = 'Continue'
    $script:stepStatus = 'Already current'
    & $Executable @Arguments 2>&1 | ForEach-Object {
        Write-MachineLog "$_"
        if ("$_" -match 'Chocolatey upgraded [1-9]\d*/|Successfully installed') { $script:stepStatus = 'Updated' }
    }
    $code = $LASTEXITCODE
    if ($code -notin $SuccessCodes) { throw ('Updater exited with 0x{0:X8}.' -f [int]$code) }
    if ($code -eq 3010) {
        $script:stepStatus = 'Updated'
        Write-MachineLog 'Installer requested a restart. No restart was initiated.'
    }
}

$updates = [ordered]@{
    'Chocolatey' = { Invoke-MachineUpdate $choco ($chocoArgs + 'chocolatey') $chocoSuccessCodes }
    'Python 3.15' = {
        # Chocolatey can otherwise resolve installed python/python3 metapackages to a different Python line.
        Invoke-MachineUpdate $choco ($chocoArgs + @('python315', '--ignore-dependencies', '--install-arguments', '/norestart')) $chocoSuccessCodes
    }
    'Node.js' = {
        $node = Join-Path $env:ProgramFiles 'nodejs\node.exe'
        $current = (& $node --version | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $current -notmatch '^v(\d+)\.\d+\.\d+$') {
            throw 'Could not determine the installed Node.js release line.'
        }
        $major = $Matches[1]
        $versions = & $winget show --id OpenJS.NodeJS --exact --source winget --versions --disable-interactivity --accept-source-agreements
        if ($LASTEXITCODE -ne 0) { throw 'Could not list the Node.js versions published in WinGet.' }
        $version = $versions | ForEach-Object { "$_".Trim() } | Where-Object { $_ -match "^$major\.\d+\.\d+$" } |
            Sort-Object { [version]$_ } -Descending | Select-Object -First 1
        if (-not $version) { throw "No WinGet release found for Node.js $major." }
        if ([version]$version -gt [version]$current.Substring(1)) {
            Invoke-MachineUpdate $winget ($wingetArgs + @('OpenJS.NodeJS', '--version', $version)) @(0, $noUpdate)
            if ((& $node --version | Out-String).Trim() -ne "v$version") {
                throw "Node.js did not reach v$version."
            }
            $script:stepStatus = 'Updated'
        } else {
            Write-MachineLog "Node.js $current is current on its release line."
        }
    }
    'Git for Windows' = { Invoke-MachineUpdate $winget ($wingetArgs + 'Git.Git') @(0, $noUpdate) }
}
$failed = $false
$summary = [ordered]@{}
foreach ($update in $updates.GetEnumerator()) {
    Write-MachineLog "Starting $($update.Key)"
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $script:stepStatus = 'Already current'
    try {
        & $update.Value
    } catch {
        $failed = $true
        $script:stepStatus = 'Failed'
        Write-MachineLog "FAILED $($update.Key): $($_.Exception.Message)"
    }
    $summary[$update.Key] = $script:stepStatus
    Write-MachineLog ('{0}: {1} ({2:N1}s)' -f $update.Key, $script:stepStatus, $timer.Elapsed.TotalSeconds)
}
Write-MachineLog ('Summary: ' + (($summary.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; '))
if ($failed) {
    Write-MachineLog "Update failed. Scratch files retained at $scratch"
    exit 1
}
try {
    $resolved = (Resolve-Path -LiteralPath $scratch).ProviderPath
    if ($resolved -ne $scratch -or
        ((Get-Item -LiteralPath $scratch -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        (Get-ChildItem -LiteralPath $scratch -Recurse -Force |
            Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint })) {
        throw "Unexpected scratch path or link at $scratch"
    }
    Remove-Item -LiteralPath $scratch -Recurse -Force
    $previousScript = "$installedScript.previous"
    if (Test-Path -LiteralPath $previousScript -PathType Leaf) {
        Remove-Item -LiteralPath $previousScript -Force
    }
    Write-MachineLog 'Removed updater scratch files and any previous script copy.'
} catch {
    Write-MachineLog "FAILED cleanup: $($_.Exception.Message)"
    exit 1
}
exit 0
