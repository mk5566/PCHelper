#Requires -Version 5.1
# PC Helper Machine App Updates runs the protected copy elevated. -Check and -WhatIf report only.
# Elevated registration stages the file, retains the previous script, and restores the task if registration fails.
[CmdletBinding(SupportsShouldProcess)]
param([switch]$Register, [switch]$Check)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$PSNativeCommandUseErrorActionPreference = $false
$taskName = 'PC Helper Machine App Updates'
$installDir = Join-Path $env:ProgramFiles 'PC Helper App Updater'
$installedScript = Join-Path $installDir 'Update-PCMachineApps.ps1'
$previousScript = "$installedScript.previous"
$powerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$actionArguments = '-NoProfile -NonInteractive -WindowStyle Hidden -File "{0}"' -f $installedScript
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$trustedOwners = @(
    'S-1-5-18'       # SYSTEM
    'S-1-5-32-544'   # Administrators
    'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464' # TrustedInstaller
)
$scratch = Join-Path $installDir 'temp'
$log = Join-Path $installDir 'machine-app-updates.log'
$script:writeLog = $false

function Write-MachineLog([string]$Message) {
    $line = '{0:yyyy-MM-dd HH:mm:ss zzz} {1}' -f [DateTimeOffset]::Now, $Message
    Write-Host $line
    if ($script:writeLog) { Add-Content -LiteralPath $log -Encoding UTF8 -Value $line }
}

# Keep the standalone entrypoints' mutex name, access rights, and wait policy in sync.
function Open-UpdaterMutex([string]$Name = 'Global\PCHelperAppUpdates') {
    $rights = [Security.AccessControl.MutexRights]'Synchronize, Modify'
    if ($PSVersionTable.PSEdition -eq 'Desktop') { $api = [Threading.Mutex] }
    else {
        Add-Type -AssemblyName System.Threading.AccessControl
        $api = [Threading.MutexAcl]
    }
    $security = [Security.AccessControl.MutexSecurity]::new()
    foreach ($sid in 'S-1-5-11','S-1-5-32-544','S-1-5-18') { # Authenticated Users, Administrators, SYSTEM
        $principal = [Security.Principal.SecurityIdentifier]::new($sid)
        $security.AddAccessRule([Security.AccessControl.MutexAccessRule]::new($principal, $rights, 'Allow'))
    }
    $existing = $null
    if ($api::TryOpenExisting($Name, $rights, [ref]$existing)) { return $existing }
    $created = $false
    try {
        if ($PSVersionTable.PSEdition -eq 'Desktop') {
            return [Threading.Mutex]::new($false, $Name, [ref]$created, $security)
        }
        return $api::Create($false, $Name, [ref]$created, $security)
    } catch [UnauthorizedAccessException] {
        # Another process can create it after TryOpenExisting. Reopen with wait/release rights only.
        return $api::OpenExisting($Name, $rights)
    }
}

function Wait-UpdaterMutex([Threading.Mutex]$Mutex, [TimeSpan]$Timeout, [scriptblock]$Log) {
    & $Log "Waiting for updater lock Global\PCHelperAppUpdates (up to $($Timeout.TotalSeconds) seconds)."
    try {
        if ($Mutex.WaitOne($Timeout)) { return }
    } catch [Threading.AbandonedMutexException] { return }
    throw "Timed out waiting for updater lock Global\PCHelperAppUpdates after $($Timeout.TotalSeconds) seconds."
}

function Get-MachineItem([string]$Path, [bool]$Directory, [switch]$AllowMissing, [switch]$ValidateAccess) {
    try { $item = Get-Item -LiteralPath $Path -Force } catch [System.Management.Automation.ItemNotFoundException] {
        if ($AllowMissing) { return }
        throw
    }
    if ($item.PSIsContainer -ne $Directory -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Unexpected file type or reparse point: $Path"
    }
    $acl = Get-Acl -LiteralPath $Path
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trustedOwners) {
        throw "Unexpected owner: $Path"
    }
    if ($ValidateAccess) {
        $writable = [Security.AccessControl.FileSystemRights]'Write, Delete, DeleteSubdirectoriesAndFiles, ChangePermissions, TakeOwnership'
        $writeMask = [long]$writable -bor 0x50000000 # Include GENERIC_WRITE and GENERIC_ALL.
        foreach ($rule in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
            if ($rule.AccessControlType -ne 'Allow' -or $rule.IdentityReference.Value -in $trustedOwners) { continue }
            # Program Files grants CREATOR OWNER rights on descendants created by trusted principals.
            if ($rule.IdentityReference.Value -eq 'S-1-3-0' -and
                ($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly)) { continue }
            if ([long]$rule.FileSystemRights -band $writeMask) { throw "Untrusted write access: $Path" }
        }
    }
    $item
}

function Set-AdministratorOwner([string]$Path) {
    $acl = Get-Acl -LiteralPath $Path
    $admin = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]) -ne $admin) {
        $acl.SetOwner($admin)
        Set-Acl -LiteralPath $Path -AclObject $acl
    }
}

function Get-ProtectedDirectory {
    $ancestors = [Collections.Generic.Stack[string]]::new()
    for ($parent = [IO.Directory]::GetParent($installDir); $parent; $parent = $parent.Parent) {
        $ancestors.Push($parent.FullName)
    }
    while ($ancestors.Count) {
        $path = $ancestors.Pop()
        $null = Get-MachineItem $path $true -ValidateAccess:($path -eq $env:ProgramFiles)
    }
    Get-MachineItem $installDir $true -AllowMissing -ValidateAccess
}

function Assert-ProtectedScript([string]$Path) {
    $null = Get-MachineItem $Path $false -ValidateAccess
    $tokens = $null
    $parseErrors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw "Protected script has PowerShell syntax errors: $Path" }
}

function Get-MachineTask {
    try {
        Get-ScheduledTask -TaskName $taskName -TaskPath '\'
    } catch {
        $notFound = @('CmdletizationQuery_NotFound,Get-ScheduledTask', 'HRESULT 0x80041002,Get-ScheduledTask')
        if ($_.FullyQualifiedErrorId -notin $notFound) { throw }
    }
}

function Assert-ExpectedTask($Task) {
    # This PC uses one admin principal. Refresh under the account that originally registered the task.
    $sid = $null
    $user = [string]$Task.Principal.UserId
    if ($user -match '^S-\d-') { $sid = [Security.Principal.SecurityIdentifier]::new($user) }
    elseif ($user) { $sid = [Security.Principal.NTAccount]::new($user).Translate([Security.Principal.SecurityIdentifier]) }
    $actions = @($Task.Actions)
    if ($sid -ne $identity.User -or $Task.Principal.LogonType -ne 'Interactive' -or
        $Task.Principal.RunLevel -ne 'Highest' -or $actions.Count -ne 1 -or
        $actions[0].CimClass.CimClassName -ne 'MSFT_TaskExecAction' -or
        $actions[0].Execute -ne $powerShell -or $actions[0].Arguments -cne $actionArguments -or
        $actions[0].WorkingDirectory -ne $installDir) {
        throw "Unexpected task principal or action for $taskName."
    }
}

function Install-ProtectedUpdater($Existing, [string]$PreviousTaskXml, [string]$Source) {
    $nonce = [guid]::NewGuid().ToString('N')
    $stage = Join-Path $installDir ".updater-$nonce.new"
    $rollback = Join-Path $installDir ".updater-$nonce.rollback"
    $createdDirectory = $false
    $installed = $false
    $registrationAttempted = $false
    try {
        if (-not $Existing) {
            if (Get-ProtectedDirectory) { throw "Protected directory appeared while staging: $installDir" }
            $null = New-Item -ItemType Directory -Path $installDir
            $createdDirectory = $true
            Set-AdministratorOwner $installDir
        }
        $null = Get-ProtectedDirectory
        [IO.File]::Copy($Source, $stage)
        Set-AdministratorOwner $stage
        Assert-ProtectedScript $stage
        if ((Get-FileHash -LiteralPath $Source).Hash -ne (Get-FileHash -LiteralPath $stage).Hash) {
            throw 'Staged updater hash does not match the source.'
        }

        $current = Get-MachineTask
        if ($Existing) {
            if (-not $current -or $current.State -eq 'Running' -or
                (Export-ScheduledTask -TaskName $taskName -TaskPath '\') -cne $PreviousTaskXml) {
                throw 'The protected task changed or started while staging.'
            }
            Assert-ExpectedTask $current
            Assert-ProtectedScript $installedScript
            [IO.File]::Replace($stage, $installedScript, $rollback)
        } else {
            if ($current) { throw 'The protected task appeared while staging.' }
            [IO.File]::Move($stage, $installedScript)
        }
        $installed = $true
        Assert-ProtectedScript $installedScript

        $registrationAttempted = $true
        if ($Existing) {
            $null = Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Xml $PreviousTaskXml -Force
        } else {
            $principal = New-ScheduledTaskPrincipal -UserId $identity.Name -LogonType Interactive -RunLevel Highest
            $trigger = New-ScheduledTaskTrigger -Weekly -WeeksInterval 1 -DaysOfWeek Monday -At '10:00'
            $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 2) -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
            $action = New-ScheduledTaskAction -Execute $powerShell -WorkingDirectory $installDir -Argument $actionArguments
            $definition = @{ TaskName = $taskName; TaskPath = '\'; Principal = $principal; Trigger = $trigger; Settings = $settings; Action = $action }
            $null = Register-ScheduledTask @definition
        }
        Assert-ExpectedTask (Get-MachineTask)
        if ($Existing) {
            Assert-ProtectedScript $rollback
            if (Get-MachineItem $previousScript $false -AllowMissing -ValidateAccess) {
                Assert-ProtectedScript $previousScript
                [IO.File]::Replace($rollback, $previousScript, [NullString]::Value)
            } else {
                [IO.File]::Move($rollback, $previousScript)
            }
        }
    } catch {
        $failure = $_
        $rollbackErrors = [Collections.Generic.List[string]]::new()
        if ($Existing -and ($installed -or [IO.File]::Exists($rollback))) {
            try {
                Assert-ProtectedScript $rollback
                if (Get-MachineItem $installedScript $false -AllowMissing -ValidateAccess) {
                    [IO.File]::Replace($rollback, $installedScript, [NullString]::Value)
                } else {
                    [IO.File]::Move($rollback, $installedScript)
                }
                Assert-ProtectedScript $installedScript
            } catch { $rollbackErrors.Add("Protected script: $($_.Exception.Message)") }
        }
        if ($registrationAttempted) {
            try {
                $current = Get-MachineTask
                if ($Existing) {
                    if (-not $current -or (Export-ScheduledTask -TaskName $taskName -TaskPath '\') -cne $PreviousTaskXml) {
                        $null = Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Xml $PreviousTaskXml -Force
                    }
                    Assert-ExpectedTask (Get-MachineTask)
                } elseif ($current) {
                    Assert-ExpectedTask $current
                    Unregister-ScheduledTask -TaskName $taskName -TaskPath '\' -Confirm:$false
                    if (Get-MachineTask) { throw 'The failed first-install task still exists.' }
                }
            } catch { $rollbackErrors.Add("Task definition: $($_.Exception.Message)") }
        }
        if ($createdDirectory -and -not $rollbackErrors.Count) {
            try {
                $null = Get-ProtectedDirectory
                if (Get-MachineItem $installedScript $false -AllowMissing -ValidateAccess) { [IO.File]::Delete($installedScript) }
                if (Get-MachineItem $stage $false -AllowMissing -ValidateAccess) { [IO.File]::Delete($stage) }
                [IO.Directory]::Delete($installDir)
            } catch { $rollbackErrors.Add("First-install cleanup: $($_.Exception.Message)") }
        }
        if ($rollbackErrors.Count) {
            throw "Registration failed: $($failure.Exception.Message). Rollback incomplete: $($rollbackErrors -join '; ')."
        }
        throw $failure
    } finally {
        if ([IO.File]::Exists($stage)) {
            $null = Get-ProtectedDirectory
            $null = Get-MachineItem $stage $false -ValidateAccess
            [IO.File]::Delete($stage)
        }
    }
}

function Invoke-MachineTool([string]$Executable, [string[]]$Arguments, [int[]]$SuccessCodes = @(0), [switch]$Capture) {
    if (-not $Executable -or -not (Test-Path -LiteralPath $Executable -PathType Leaf)) {
        throw "Updater executable unavailable: $Executable"
    }
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = & $Executable @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previousPreference }
    if (-not $Capture -or $code -notin $SuccessCodes) { $output | ForEach-Object { Write-MachineLog "$_" } }
    if ($code -notin $SuccessCodes) { throw ('{0} exited with 0x{1:X8}.' -f $Executable, [int]$code) }
    if ($code -eq 3010) { Write-MachineLog 'Installer requested a restart. No restart was initiated.' }
    if ($Capture) { $output | ForEach-Object { [string]$_ } }
}

function Read-MachineVersion([string]$File, [string]$Pattern) {
    $lines = Invoke-MachineTool $File @('--version') -Capture
    if (($lines -join [Environment]::NewLine).Trim() -notmatch $Pattern) {
        throw "Unexpected installed version from $File."
    }
    $Matches[1]
}

function Read-ChocolateyVersion([string]$Package) {
    $pattern = '^{0}\|([^|]+)$' -f [regex]::Escape($Package)
    $rows = @(Invoke-MachineTool $choco @('list', '--exact', $Package, '--limit-output', '--no-progress') -Capture)
    $versions = @($rows | ForEach-Object { if ($_ -match $pattern) { $Matches[1] } })
    if ($versions.Count -gt 1) { throw "Ambiguous installed Chocolatey package: $Package." }
    $versions | Select-Object -First 1
}

function Update-ChocolateyPackage([string]$Package, [string[]]$Options = @()) {
    $before = Read-ChocolateyVersion $Package
    if (-not $before) {
        $script:stepStatus = 'Deferred'
        Write-MachineLog "Chocolatey package $Package is absent."
        return
    }
    if (-not $script:queriedChocolatey) {
        $script:outdatedChocolatey = @(Invoke-MachineTool $choco (@('outdated', '--limit-output', '--no-progress') +
            $chocoSource) @(0, 2) -Capture)
        $script:queriedChocolatey = $true
    }
    $pattern = '^{0}\|[^|]+\|([^|]+)\|false$' -f [regex]::Escape($Package)
    $available = @($script:outdatedChocolatey | ForEach-Object { if ($_ -match $pattern) { $Matches[1] } })
    if ($available.Count -gt 1) { throw "Ambiguous available Chocolatey package: $Package." }
    Write-MachineLog "Chocolatey package $Package installed $before; eligible newer release: $($available -join ',')."
    $script:stepStatus = if ($available.Count) { 'Update available' } else { 'Already current' }
    if ($preflight) { return }

    Invoke-MachineTool $choco ($chocoArgs + $Package + $Options) @(0, 2, 3010)
    $after = Read-ChocolateyVersion $Package
    if (-not $after) { throw "Chocolatey package $Package disappeared during the update." }
    Write-MachineLog "Chocolatey package $Package after updater: $after"
    if ($after -ne $before) { $script:stepStatus = 'Updated' }
    elseif ($available.Count) { $script:stepStatus = 'Deferred' }
}

function Assert-MachineScratch {
    $null = Get-MachineItem $scratch $true -ValidateAccess
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($scratch)
    while ($pending.Count) {
        foreach ($item in Get-ChildItem -LiteralPath $pending.Pop() -Force) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Unexpected link in machine updater scratch: $($item.FullName)"
            }
            if ($item.PSIsContainer) { $pending.Push($item.FullName) }
        }
    }
}

$mutex = $null
$locked = $false
try {
    if ($Register -and $Check) { throw 'Use -Check for update preflight or -Register -WhatIf for registration preflight.' }

    $operation = if ($Register) { 'Register the protected machine updater' } else { 'Apply authorized machine app updates' }
    $preflight = $Check -or -not $PSCmdlet.ShouldProcess($taskName, $operation)
    if (-not $preflight -and -not ([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Machine updates and task registration require an elevated PowerShell session.'
    }
    if (-not $preflight -and -not $Register) {
        if ($PSCommandPath -ne $installedScript -or -not (Get-ProtectedDirectory)) {
            throw 'Machine apply mode requires the registered protected copy.'
        }
        Assert-ProtectedScript $installedScript
        $null = Get-MachineItem "$log.previous" $false -AllowMissing -ValidateAccess
        if (-not (Get-MachineItem $log $false -AllowMissing -ValidateAccess)) {
            $null = New-Item -ItemType File -Path $log
            Set-AdministratorOwner $log
        }
        $script:writeLog = $true
    }
    $mutex = Open-UpdaterMutex
    $timeout = if ($preflight) { [TimeSpan]::FromSeconds(60) } else { [TimeSpan]::FromMinutes(90) }
    Wait-UpdaterMutex $mutex $timeout { param($message) Write-MachineLog $message }
    $locked = $true

    if ($Register) {
        $existing = Get-MachineTask
        $directory = Get-ProtectedDirectory
        if ($existing) {
            Assert-ExpectedTask $existing
            if ($existing.State -eq 'Running' -or -not $directory) { throw 'The protected task is running or its directory is missing.' }
            Assert-ProtectedScript $installedScript
            if (Get-MachineItem $previousScript $false -AllowMissing -ValidateAccess) { Assert-ProtectedScript $previousScript }
        } elseif ($directory) {
            throw "Unexpected existing directory without its task: $installDir"
        }
        if (-not $preflight) {
            $oldXml = if ($existing) { Export-ScheduledTask -TaskName $taskName -TaskPath '\' }
            Install-ProtectedUpdater $existing $oldXml $PSCommandPath
            Write-MachineLog 'Protected updater and task verified.'
        }
        Write-MachineLog 'Exit code: 0'
        exit 0
    }
    if (-not $preflight) {
        $logItem = Get-MachineItem $log $false -ValidateAccess
        if ($logItem.Length -ge 2MB) {
            $null = Get-MachineItem "$log.previous" $false -AllowMissing -ValidateAccess
            Move-Item -LiteralPath $log -Destination "$log.previous" -Force
            $null = New-Item -ItemType File -Path $log
            Set-AdministratorOwner $log
        }
        $env:Path = "$env:SystemRoot\System32;$env:SystemRoot;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
        if (-not (Get-MachineItem $scratch $true -AllowMissing -ValidateAccess)) {
            $null = New-Item -ItemType Directory -Path $scratch
            Set-AdministratorOwner $scratch
        }
        Assert-MachineScratch
        $env:TEMP = $env:TMP = $scratch
    }

    $choco = Join-Path $env:ProgramData 'chocolatey\bin\choco.exe'
    $winget = if ($preflight) { Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe' } else {
        $appInstaller = Get-AppxPackage -Name Microsoft.DesktopAppInstaller | Select-Object -First 1
        if ($appInstaller) { Join-Path $appInstaller.InstallLocation 'winget.exe' }
    }
    $noUpdate = [int]0x8A15002B
    $noPackage = [int]0x8A150014
    $chocoSource = @('--source', 'https://community.chocolatey.org/api/v2/')
    $chocoArgs = @('upgrade', '--yes', '--no-progress', '--skip-if-not-installed') + $chocoSource
    $wingetArgs = @('upgrade', '--exact', '--source', 'winget', '--silent', '--disable-interactivity',
        '--accept-source-agreements', '--accept-package-agreements', '--id')
    $script:queriedChocolatey = $false

    $updates = [ordered]@{
        'Chocolatey' = { Update-ChocolateyPackage 'chocolatey' }
        'Python 3.15' = {
            # Stay on the standalone Python line and skip the generic metapackages.
            Update-ChocolateyPackage 'python315' @('--ignore-dependencies', '--install-arguments', '/norestart')
        }
        'Node.js' = {
            $node = Join-Path $env:ProgramFiles 'nodejs\node.exe'
            $current = [version](Read-MachineVersion $node '^v(\d+\.\d+\.\d+)$')
            $major = $current.Major
            $show = @('show', '--id', 'OpenJS.NodeJS', '--exact', '--source', 'winget', '--versions', '--disable-interactivity')
            if (-not $preflight) { $show += '--accept-source-agreements' }
            $versions = Invoke-MachineTool $winget $show -Capture
            $latest = $versions | ForEach-Object { $_.Trim() } | Where-Object { $_ -match "^$major\.\d+\.\d+$" } |
                ForEach-Object { [version]$_ } | Sort-Object -Descending | Select-Object -First 1
            if (-not $latest) { throw "No WinGet release found for Node.js $major." }
            Write-MachineLog "Node.js installed $current, available $latest."
            if ($latest -gt $current) {
                $script:stepStatus = 'Update available'
                if (-not $preflight) {
                    Invoke-MachineTool $winget ($wingetArgs + @('OpenJS.NodeJS', '--version', "$latest")) @(0, $noUpdate)
                    $after = [version](Read-MachineVersion $node '^v(\d+\.\d+\.\d+)$')
                    if ($after -ne $latest) { throw "Node.js did not reach v$latest; installed v$after." }
                    $script:stepStatus = 'Updated'
                }
            }
        }
        'Git for Windows' = {
            $git = Join-Path $env:ProgramFiles 'Git\cmd\git.exe'
            $pattern = '^git version (\d+\.\d+\.\d+\.windows\.\d+)$'
            $before = [version]((Read-MachineVersion $git $pattern) -replace '\.windows', '')
            $query = @('list', '--id', 'Git.Git', '--exact', '--source', 'winget', '--upgrade-available', '--disable-interactivity')
            if (-not $preflight) { $query += '--accept-source-agreements' }
            $report = Invoke-MachineTool $winget $query @(0, $noUpdate, $noPackage) -Capture
            $available = [bool]($report -match '^\s*.+\sGit\.Git\s+\S+\s+\S+')
            $script:stepStatus = if ($available) { 'Update available' } else { 'Already current' }
            Write-MachineLog "Git for Windows installed $before."
            if (-not $preflight) {
                Invoke-MachineTool $winget ($wingetArgs + 'Git.Git') @(0, $noUpdate)
                $after = [version]((Read-MachineVersion $git $pattern) -replace '\.windows', '')
                Write-MachineLog "Git for Windows after WinGet: $after."
                if ($after -gt $before) { $script:stepStatus = 'Updated' }
                elseif ($available) { $script:stepStatus = 'Deferred' }
            }
        }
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
    if (-not $preflight) {
        if ($failed) { Write-MachineLog "Update failed. Scratch files retained at $scratch" }
        else {
            try {
                Assert-MachineScratch
                Remove-Item -LiteralPath $scratch -Recurse -Force
            } catch {
                $failed = $true
                $summary['Scratch cleanup'] = 'Failed'
                Write-MachineLog "Scratch cleanup: Failed ($($_.Exception.Message))"
            }
        }
    }
    Write-MachineLog ('Summary: ' + (($summary.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; '))
    $exitCode = [int]$failed
    Write-MachineLog "Exit code: $exitCode"
    exit $exitCode
} catch {
    Write-MachineLog "FAILED updater: $($_.Exception.Message)"
    Write-MachineLog 'Exit code: 1'
    exit 1
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}
