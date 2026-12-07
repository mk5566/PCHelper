#Requires -Version 5.1
# PC Helper App Updates runs this file as the task user without elevation.
# -Check and -WhatIf report only. Portable updates retain a verified rollback generation beside the app.
[CmdletBinding(SupportsShouldProcess)]
param([switch]$Check)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$PSNativeCommandUseErrorActionPreference = $false
$logDir = Join-Path $PSScriptRoot '..\work'
$log = Join-Path $logDir 'app-updates.log'
$grok = Join-Path $env:USERPROFILE '.grok\bin\grok.exe'
$agy = Join-Path $env:LOCALAPPDATA 'agy\bin\agy.exe'
$codex = Join-Path $env:LOCALAPPDATA 'Programs\OpenAI\Codex\bin\codex.exe'
$winget = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
$openCode = 'C:\Apps\OpenCode\opencode.exe'
$git = Join-Path $env:ProgramFiles 'Git\cmd\git.exe'
$claude = Join-Path $env:USERPROFILE '.local\bin\claude.exe'
$herdr = Join-Path $env:USERPROFILE '.herdr\packages\standalone\current\herdr.exe'
$cswap = Join-Path $env:LOCALAPPDATA 'claude-swap\venv\Scripts\cswap.exe'
$cswapPython = Join-Path $env:LOCALAPPDATA 'claude-swap\venv\Scripts\python.exe'
$portableOwners = @(
    [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    'S-1-5-18'       # SYSTEM
    'S-1-5-32-544'   # Administrators
    'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464' # TrustedInstaller
)

function Write-UpdateLog([string]$Message) {
    $line = '{0:yyyy-MM-dd HH:mm:ss zzz} {1}' -f [DateTimeOffset]::Now, $Message
    Write-Host $line
    if ($script:writeLog) { Add-Content -LiteralPath $log -Value $line -Encoding UTF8 }
}

function Invoke-Tool([string]$File, [string[]]$Arguments, [int[]]$SuccessCodes = @(0), [switch]$Capture) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { throw "Missing executable: $File" }
    # Native stderr often carries progress or version messages.
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = & $File @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previousPreference }
    $output | ForEach-Object { Write-UpdateLog "$_" }
    if ($code -notin $SuccessCodes) { throw ('{0} exited with 0x{1:X8}' -f $File, [int]$code) }
    if ($Capture) { $output | ForEach-Object { [string]$_ } }
}

function Test-ArchiveEntries([string]$Tar, [string]$Archive) {
    $names = @(& $Tar -tf $Archive)
    $code = $LASTEXITCODE
    if ($code -ne 0 -or -not $names.Count) { throw 'Could not list archive entries.' }
    $types = @(& $Tar -tvf $Archive)
    $code = $LASTEXITCODE
    if ($code -ne 0 -or $types.Count -ne $names.Count -or
        ($types | Where-Object { $_ -notmatch '^[-d]' })) {
        throw 'Archive contains unsupported entries, including possible links.'
    }
    foreach ($name in $names) {
        if ($name -in '.', './') { continue }
        $relative = $name -replace '^\./', ''
        if ($relative -match '^/|[:\\\x00-\x1f]|(?:^|/)\.\.(?:/|$)|(?:^|/)(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:[./]|$)|[. ](?:/|$)') {
            throw "Unsafe archive entry: $name"
        }
    }
}

function Read-CliVersion([string]$File) {
    Read-ToolVersion $File '^(?:codex-cli\s+)?v?(\d+\.\d+\.\d+)$'
}

function Read-ToolVersion([string]$File, [string]$Pattern) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { throw "Missing executable: $File" }
    $output = & $File --version
    $code = $LASTEXITCODE
    if ($code -ne 0 -or ($output -join "`n").Trim() -notmatch $Pattern) {
        throw "Unexpected CLI version from $File."
    }
    $Matches[1]
}

function Get-ClaudeUpdateChannel {
    # Documented native channels. An absent setting uses latest.
    $channel = 'latest'
    $settings = Join-Path $env:USERPROFILE '.claude\settings.json'
    if (Test-Path -LiteralPath $settings -PathType Leaf) {
        $config = Get-Content -LiteralPath $settings -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($config.PSObject.Properties.Name -contains 'autoUpdatesChannel' -and $config.autoUpdatesChannel) {
            $channel = [string]$config.autoUpdatesChannel
        }
    }
    if ($channel -notin @('latest', 'stable')) {
        throw "Unsupported Claude Code update channel '$channel'."
    }
    $channel
}

function Update-ReleaseCli([string]$Name, [string]$File, [string]$Repo, [string]$TagPrefix, [string]$WindowsAsset) {
    $installed = Read-CliVersion $File
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -TimeoutSec 25
    if ($release.draft -or $release.prerelease -or $release.tag_name -notmatch "^$TagPrefix(\d+\.\d+\.\d+)$" -or
        -not ($release.assets | Where-Object name -match $WindowsAsset)) {
        throw "No stable Windows release metadata found for $Name."
    }
    $latest = $release.tag_name.Substring($TagPrefix.Length)
    if ((Compare-AppVersion $Name $installed $latest) -and -not $preflight) {
        Invoke-Tool $File @('update')
        $after = Read-CliVersion $File
        if ([version]$after -gt [version]$installed) { $script:stepStatus = 'Updated' }
        else { $script:stepStatus = 'Deferred'; Write-UpdateLog 'Vendor updater did not install the published release yet.' }
    }
}

function Get-OpenCodeVersion([string]$File) {
    Read-ToolVersion $File '^(?:opencode\s+)?v?(\d+\.\d+\.\d+)$'
}

function Compare-AppVersion([string]$Name, [string]$Installed, [string]$Available) {
    $versionPattern = '^\d+\.\d+\.\d+(?:\.\d+)?$'
    if ($Installed -notmatch $versionPattern -or $Available -notmatch $versionPattern) {
        throw "Unexpected version for ${Name}: installed '$Installed', available '$Available'."
    }
    # Treat 1.2.3 and 1.2.3.0 as the same version.
    $current = [version]($Installed -replace '^(\d+\.\d+\.\d+)$', '$1.0')
    $latest = [version]($Available -replace '^(\d+\.\d+\.\d+)$', '$1.0')
    $status = if ($latest -gt $current) { 'UPDATE AVAILABLE' } else { 'No newer release' }
    $script:stepStatus = if ($latest -gt $current) { 'Update available' } else { 'Already current' }
    Write-UpdateLog "${Name}: installed $Installed, available $Available. $status"
    return ($latest -gt $current)
}

function Get-PortableVersion([string]$File) {
    return (Get-Item -LiteralPath $File).VersionInfo.ProductVersion
}

function Get-PortableItem([string]$Path, [bool]$Directory, [switch]$AllowMissing, [switch]$CheckOwner) {
    try { $item = Get-Item -LiteralPath $Path -Force } catch [System.Management.Automation.ItemNotFoundException] {
        if ($AllowMissing) { return }
        throw
    }
    if ($item.PSIsContainer -ne $Directory -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Unexpected file type or reparse point: $Path"
    }
    if ($CheckOwner) {
        $owner = (Get-Acl -LiteralPath $Path).GetOwner([Security.Principal.SecurityIdentifier]).Value
        if ($owner -notin $portableOwners) { throw "Unexpected owner: $Path" }
    }
    $item
}

function Get-PortableEntries([string]$Directory) {
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($Directory)
    while ($pending.Count) {
        foreach ($item in Get-ChildItem -LiteralPath $pending.Pop() -Force) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Unexpected reparse point in portable tree: $($item.FullName)"
            }
            if ($item.PSIsContainer) { $pending.Push($item.FullName) }
            $item
        }
    }
}

function Get-PortableTarget([string]$Name, [string]$File) {
    if (-not [IO.Path]::IsPathRooted($File)) { throw "Expected an absolute portable executable path: $File" }
    $File = [IO.Path]::GetFullPath($File)
    $root = [IO.Directory]::GetParent($File)
    if (-not $root -or -not $root.Parent -or -not [IO.Path]::GetFileName($File)) {
        throw "Expected a portable install directory below the volume root: $File"
    }
    $ancestors = [Collections.Generic.Stack[string]]::new()
    for ($parent = $root.Parent; $parent; $parent = $parent.Parent) { $ancestors.Push($parent.FullName) }
    while ($ancestors.Count) { $null = Get-PortableItem ($ancestors.Pop()) $true -CheckOwner }
    $null = Get-PortableItem $root.FullName $true -AllowMissing -CheckOwner
    $work = Join-Path $root.Parent.FullName ('.pc-helper-' + $root.Name + '-update')
    [pscustomobject]@{
        Name = $Name
        Root = $root.FullName
        File = $File
        Exe = [IO.Path]::GetFileName($File)
        Work = $work
        Stage = "$work-stage"
        Next = Join-Path $work 'next'
        Previous = Join-Path $work 'previous'
        Pending = Join-Path $work 'pending.json'
        Verified = Join-Path $work 'verified.json'
        Cleanup = Join-Path $work 'cleanup.json'
        VerifiedDuringRecovery = $false
    }
}

function Read-PortableManifest($Target, [string]$Path) {
    $record = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($record.Root -ne $Target.Root -or $record.Executable -ne $Target.Exe -or
        $record.Before -notmatch '^\d+\.\d+\.\d+(\.\d+)?$' -or
        $record.After -notmatch '^\d+\.\d+\.\d+(\.\d+)?$') {
        throw "Invalid portable rollback manifest: $Path"
    }
    $record
}

function Save-RejectedPortableRoot($Target, [string]$Path) {
    $null = Get-PortableItem $Path $true -CheckOwner
    $null = Get-PortableEntries $Path
    $parent = Split-Path -Parent $Target.Root
    $name = Split-Path -Leaf $Target.Root
    $saved = Join-Path $parent ('.pc-helper-' + $name + '-rejected-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::Move($Path, $saved)
    Write-UpdateLog "Preserved unverified portable files at $saved"
}

function Remove-PortableStage($Target) {
    if (Get-PortableItem $Target.Stage $true -AllowMissing -CheckOwner) {
        $null = Get-PortableEntries $Target.Stage
        Remove-Item -LiteralPath $Target.Stage -Recurse -Force
    }
}

function Remove-PortableWork($Target) {
    $null = Get-PortableItem $Target.Work $true -CheckOwner
    $null = Get-PortableEntries $Target.Work
    $legacyRejected = Join-Path $Target.Work 'rejected'
    if (Get-PortableItem $legacyRejected $true -AllowMissing -CheckOwner) {
        Save-RejectedPortableRoot $Target $legacyRejected
    }
    if (Get-PortableItem $Target.Verified $false -AllowMissing -CheckOwner) {
        [IO.File]::Move($Target.Verified, $Target.Cleanup)
    }
    if (Get-PortableItem $Target.Previous $true -AllowMissing -CheckOwner) {
        Remove-Item -LiteralPath $Target.Previous -Recurse -Force
    }
    Remove-Item -LiteralPath $Target.Work -Recurse -Force
}

function Test-PortableBusy($Target) {
    $names = @([IO.Path]::GetFileNameWithoutExtension($Target.Exe))
    if ($Target.Name -eq 'HandBrake') {
        $names += 'HandBrake.Worker'
        if (Get-PortableItem $Target.Root $true -AllowMissing -CheckOwner) {
            $names += @(Get-ChildItem -LiteralPath $Target.Root -File -Filter '*.exe' -Force |
                ForEach-Object { $_.BaseName })
        }
    }
    [bool](Get-Process -Name $names -ErrorAction SilentlyContinue)
}

function Repair-PortableSwap($Target, [switch]$InspectOnly, [switch]$Immediate) {
    $root = Get-PortableItem $Target.Root $true -AllowMissing -CheckOwner
    if (-not (Get-PortableItem $Target.Work $true -AllowMissing -CheckOwner)) {
        if (-not $root) { throw "Portable install is missing: $($Target.Root)" }
        return $true
    }
    $pending = Get-PortableItem $Target.Pending $false -AllowMissing -CheckOwner
    $verified = Get-PortableItem $Target.Verified $false -AllowMissing -CheckOwner
    $cleanup = Get-PortableItem $Target.Cleanup $false -AllowMissing -CheckOwner
    $previous = Get-PortableItem $Target.Previous $true -AllowMissing -CheckOwner
    $markerCount = [int]($null -ne $pending) + [int]($null -ne $verified) + [int]($null -ne $cleanup)
    if ($markerCount -gt 1 -or ($null -ne $previous -and $markerCount -eq 0)) {
        throw "Ambiguous portable rollback state: $($Target.Work) (phase markers found: $markerCount)."
    }
    if ($verified) {
        if (-not ($root -and $previous)) { throw "Verified portable generation is missing: $($Target.Work)" }
        return $true
    }
    if ($pending) {
        $record = Read-PortableManifest $Target $Target.Pending
        if (-not ($root -or $previous)) { throw "Portable rollback generation is missing: $($Target.Work)" }
        if ($InspectOnly -or (Test-PortableBusy $Target)) {
            Write-UpdateLog "Portable rollback pending for $($Target.Exe): $($Target.Pending)"
            return $false
        }
        $null = Get-PortableEntries $Target.Work
        if ($previous) {
            $null = Get-PortableItem (Join-Path $Target.Previous $Target.Exe) $false -CheckOwner
            if ($root) {
                if (-not $Immediate) {
                    $reached = $false
                    try {
                        $null = Get-PortableItem $Target.File $false -CheckOwner
                        $current = Read-PortablePackageVersion $Target.Name $Target.File
                        $reached = ((ConvertTo-PortableVersion $current) -eq (ConvertTo-PortableVersion $record.After))
                    } catch {
                        Write-UpdateLog "Could not verify the pending portable generation: $($_.Exception.Message)"
                    }
                    if ($reached) {
                        [IO.File]::Move($Target.Pending, $Target.Verified)
                        $Target.VerifiedDuringRecovery = $true
                        Write-UpdateLog "Verified interrupted update for $($Target.Exe) at $current."
                        return $true
                    }
                }
                Save-RejectedPortableRoot $Target $Target.Root
            }
            [IO.Directory]::Move($Target.Previous, $Target.Root)
            $null = Get-PortableItem $Target.File $false -CheckOwner
            Write-UpdateLog "Recovered the previous portable generation for $($Target.Exe)."
        } else {
            $null = Get-PortableItem $Target.File $false -CheckOwner
        }
    } elseif (-not $root) {
        throw "Portable install is missing and staging has no rollback manifest: $($Target.Root)"
    }
    if (-not $InspectOnly) { Remove-PortableWork $Target }
    return $true
}

function Get-InstalledPortableTarget([string]$Name, [string]$File) {
    $target = Get-PortableTarget $Name $File
    if (-not (Repair-PortableSwap $target -InspectOnly:$preflight)) {
        $script:stepStatus = 'Deferred'
        return
    }
    $null = Get-PortableItem $target.File $false -CheckOwner
    if (-not $preflight) { Remove-PortableStage $target }
    $target
}

function Remove-VerifiedPortableWork($Target, [string]$Installed) {
    if (-not $preflight -and -not $Target.VerifiedDuringRecovery -and
        (Get-PortableItem $Target.Verified $false -AllowMissing -CheckOwner)) {
        $record = Read-PortableManifest $Target $Target.Verified
        if ((ConvertTo-PortableVersion $Installed) -eq (ConvertTo-PortableVersion $record.After)) {
            Remove-PortableWork $Target
        }
    }
}

function Write-PortableManifest($Target, [string]$Before, [string]$After) {
    $record = @{ Root = $Target.Root; Executable = $Target.Exe; Before = $Before; After = $After } | ConvertTo-Json
    $bytes = [Text.Encoding]::UTF8.GetBytes($record)
    $temporary = Join-Path $Target.Work 'manifest.tmp'
    $stream = [IO.File]::Open($temporary, 'CreateNew', 'Write', 'None')
    try {
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } finally {
        $stream.Dispose()
    }
    [IO.File]::Move($temporary, $Target.Pending)
}

function Read-PortablePackageVersion([string]$Name, [string]$File) {
    if ($Name -eq 'OpenCode') { Get-OpenCodeVersion $File }
    else { Get-PortableVersion $File }
}

function ConvertTo-PortableVersion([string]$Value) {
    [version]($Value -replace '^(\d+\.\d+\.\d+)$', '$1.0')
}

function Switch-PortableGeneration($Target, [string]$Before, [string]$After) {
    Write-PortableManifest $Target $Before $After
    try {
        [IO.Directory]::Move($Target.Root, $Target.Previous)
        [IO.Directory]::Move($Target.Next, $Target.Root)
        $installed = Read-PortablePackageVersion $Target.Name $Target.File
        if ((ConvertTo-PortableVersion $installed) -ne (ConvertTo-PortableVersion $After)) {
            throw "Installed version verification failed for $($Target.Exe): expected $After, found $installed."
        }
        [IO.File]::Move($Target.Pending, $Target.Verified)
    } catch {
        $failure = $_
        try {
            if (-not (Repair-PortableSwap $Target -Immediate)) {
                Write-UpdateLog "Rollback will retry after $($Target.Exe) exits."
            }
        } catch {
            throw "Update failed: $($failure.Exception.Message). Rollback incomplete: $($_.Exception.Message). Manifest: $($Target.Pending)"
        }
        throw $failure
    }
}

function Get-PortableSnapshot([string]$Root) {
    $directory = Get-PortableItem $Root $true -CheckOwner
    $entries = @(Get-PortableEntries $Root | Sort-Object FullName)
    $stamp = @($directory.LastWriteTimeUtc.Ticks; foreach ($entry in $entries) {
        '{0}|{1}|{2}|{3}' -f $entry.FullName, $entry.Attributes, $entry.LastWriteTimeUtc.Ticks, $entry.Length
    })
    [pscustomobject]@{
        Stamp = $stamp -join [Environment]::NewLine
        Bytes = [long](($entries | Where-Object { -not $_.PSIsContainer } | Measure-Object Length -Sum).Sum)
    }
}

function Assert-PortableFreeSpace([string]$Path, [long]$Bytes) {
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($Path))
    if ($drive.AvailableFreeSpace -lt $Bytes) {
        throw "Insufficient space to stage and keep a rollback generation for $Path."
    }
}

function Copy-PortableDirectoryAccess([string]$Source, [string]$Destination) {
    $sourceAcl = Get-Acl -LiteralPath $Source
    $destinationAcl = Get-Acl -LiteralPath $Destination
    $sidType = [Security.Principal.SecurityIdentifier]
    $destinationAcl.SetAccessRuleProtection($sourceAcl.AreAccessRulesProtected, $false)
    foreach ($rule in $destinationAcl.GetAccessRules($true, $false, $sidType)) {
        $destinationAcl.RemoveAccessRuleSpecific($rule)
    }
    foreach ($rule in $sourceAcl.GetAccessRules($true, $false, $sidType)) {
        $destinationAcl.AddAccessRule($rule)
    }
    Set-Acl -LiteralPath $Destination -AclObject $destinationAcl
}

function Install-PortableRelease([string]$Name, $Target, [string]$Installed, [string]$Latest,
    [string]$AssetName, [string]$Url, [string]$Digest, [long]$AssetBytes) {
    if (Test-PortableBusy $Target) {
        $script:stepStatus = 'Deferred'
        Write-UpdateLog "Deferred $Name because it is running."
        return
    }
    $estimate = Get-PortableSnapshot $Target.Root
    Assert-PortableFreeSpace $Target.Root ($estimate.Bytes + $AssetBytes)
    $null = New-Item -ItemType Directory -Path $Target.Stage
    try {
        $archive = Join-Path $Target.Stage $AssetName
        $payload = Join-Path $Target.Stage 'payload'
        $next = Join-Path $Target.Stage 'next'
        $null = New-Item -ItemType Directory -Path $payload
        Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $archive -TimeoutSec 300
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $Digest) {
            throw "Archive SHA-256 mismatch for $Name."
        }
        $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
        Test-ArchiveEntries $tar $archive
        Invoke-Tool $tar @('-xf', $archive, '-C', $payload)
        Remove-Item -LiteralPath $archive -Force

        $entries = @(Get-PortableEntries $payload)
        $candidate = @($entries | Where-Object { -not $_.PSIsContainer -and $_.Name -ieq $Target.Exe })
        if ($candidate.Count -ne 1) { throw "Expected one $($Target.Exe) in the archive." }
        $candidateVersion = Read-PortablePackageVersion $Name $candidate[0].FullName
        if ((ConvertTo-PortableVersion $candidateVersion) -ne (ConvertTo-PortableVersion $Latest)) {
            throw "Expected $Name $Latest, archive executable reports $candidateVersion."
        }

        $null = Get-PortableTarget $Name $Target.File
        $baseline = Get-PortableSnapshot $Target.Root
        $unpacked = [long](($entries | Where-Object { -not $_.PSIsContainer } | Measure-Object Length -Sum).Sum)
        Assert-PortableFreeSpace $Target.Root ($baseline.Bytes + $unpacked)
        $null = New-Item -ItemType Directory -Path $next
        $legacy = @('.pc-helper-previous')
        if ($Name -eq 'OpenCode') { $legacy += 'opencode.exe.previous' }
        foreach ($item in Get-ChildItem -LiteralPath $Target.Root -Force) {
            if ($item.Name -notin $legacy) { Copy-Item -LiteralPath $item.FullName -Destination $next -Recurse -Force }
        }
        $null = Get-PortableEntries $next
        $candidateRoot = $candidate[0].DirectoryName + '\'
        $files = if ($Name -eq 'OpenCode') { $candidate } else {
            $entries | Where-Object { -not $_.PSIsContainer -and
                $_.FullName.StartsWith($candidateRoot, [StringComparison]::OrdinalIgnoreCase) }
        }
        foreach ($item in $files) {
            $relative = $item.FullName.Substring($candidateRoot.Length)
            $destination = Join-Path $next $relative
            $preserve = switch ($Name) {
                'Notepad++' { $relative -match '^plugins\\Config\\|^(?:userDefineLangs|themes)\\|^(?:config|contextMenu|langs|session|shortcuts|stylers|disableNppAutoUpdate|doLocalConf|userDefineLang)\.xml$' }
                'MPC-BE' { $relative -match '\.ini$' }
                'HandBrake' { $relative -match '^portable\.ini$' }
                default { $false }
            }
            if ($preserve -and (Test-Path -LiteralPath $destination)) { continue }
            $null = New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force
            Copy-Item -LiteralPath $item.FullName -Destination $destination -Force
        }
        Copy-PortableDirectoryAccess $Target.Root $next
        Remove-Item -LiteralPath $payload -Recurse -Force
        $null = Get-PortableTarget $Name $Target.File
        if ((Test-PortableBusy $Target) -or (Get-PortableSnapshot $Target.Root).Stamp -cne $baseline.Stamp) {
            $script:stepStatus = 'Deferred'
            Write-UpdateLog "Deferred $Name because its install changed or opened during staging."
            return
        }
        if (Get-PortableItem $Target.Work $true -AllowMissing -CheckOwner) {
            $null = Get-PortableItem $Target.Verified $false -CheckOwner
            Remove-PortableWork $Target
        }
        if ((Test-PortableBusy $Target) -or (Get-PortableSnapshot $Target.Root).Stamp -cne $baseline.Stamp) {
            $script:stepStatus = 'Deferred'
            Write-UpdateLog "Deferred $Name because its install changed or opened before the swap."
            return
        }
        [IO.Directory]::Move($Target.Stage, $Target.Work)
        Switch-PortableGeneration $Target $Installed $Latest
        $script:stepStatus = 'Updated'
        Write-UpdateLog "$Name verified at $Latest. Previous generation: $($Target.Previous)"
    } finally {
        try { Remove-PortableStage $Target }
        catch { Write-UpdateLog "Portable staging cleanup failed for $Name. $($_.Exception.Message)" }
    }
}

function Update-PortableRelease([string]$Name, [string]$File, [string]$Repository, [string]$AssetPattern) {
    $target = Get-InstalledPortableTarget $Name $File
    if (-not $target) { return }
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repository/releases/latest" -TimeoutSec 25
    if (-not $release -or $release.draft -or $release.prerelease) { throw "No stable release found for $Name." }
    $latest = $release.tag_name -creplace '^v', ''
    $installed = Get-PortableVersion $File
    if (-not (Compare-AppVersion $Name $installed $latest)) {
        Remove-VerifiedPortableWork $target $installed
        return
    }

    $assetName = $AssetPattern -f $latest
    $asset = @($release.assets | Where-Object name -ceq $assetName)
    $url = "https://github.com/$Repository/releases/download/$($release.tag_name)/$assetName"
    if ($asset.Count -ne 1 -or $asset[0].browser_download_url -cne $url -or
        $asset[0].digest -notmatch '^sha256:([0-9a-f]{64})$') {
        throw "Expected one official archive with a SHA-256 digest for $assetName."
    }
    if (-not $preflight) { Install-PortableRelease $Name $target $installed $latest $assetName $url $Matches[1] $asset[0].size }
}

function Update-OpenCode {
    $target = Get-InstalledPortableTarget 'OpenCode' $openCode
    if (-not $target) { return }
    $current = Get-OpenCodeVersion $openCode
    $headers = @{ Accept = 'application/vnd.github+json' }
    $releases = Invoke-RestMethod -Uri 'https://api.github.com/repos/anomalyco/opencode/releases?per_page=30' -Headers $headers -TimeoutSec 45
    $release = $releases | Where-Object {
        -not $_.draft -and -not $_.prerelease -and $_.tag_name -match '^v\d+\.\d+\.\d+$'
    } | Sort-Object { [version]$_.tag_name.Substring(1) } -Descending | Select-Object -First 1
    if (-not $release) { throw 'No stable OpenCode release found.' }
    $latest = $release.tag_name.Substring(1)
    if (-not (Compare-AppVersion 'OpenCode' $current $latest)) {
        Remove-VerifiedPortableWork $target $current
        return
    }

    $architecture = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    $assetName = switch ($architecture) {
        'AMD64' { 'opencode-windows-x64-baseline.zip' }
        'ARM64' { 'opencode-windows-arm64.zip' }
        default { throw 'Unsupported CPU architecture for OpenCode.' }
    }
    $asset = @($release.assets | Where-Object name -ceq $assetName)
    $url = "https://github.com/anomalyco/opencode/releases/download/$($release.tag_name)/$assetName"
    if ($asset.Count -ne 1 -or $asset[0].browser_download_url -cne $url -or
        $asset[0].digest -notmatch '^sha256:([0-9a-f]{64})$') {
        throw "Expected one official archive with a SHA-256 digest for $assetName."
    }
    if (-not $preflight) { Install-PortableRelease 'OpenCode' $target $current $latest $assetName $url $Matches[1] $asset[0].size }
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

function Read-GitVersion {
    $value = Read-ToolVersion $git '^git version (\d+\.\d+\.\d+\.windows\.\d+)$'
    [version]($value -replace '\.windows', '')
}

function Test-MachineGitOwnership([datetime]$Now = (Get-Date)) {
    try {
        $machineTask = Get-ScheduledTask -TaskName 'PC Helper Machine App Updates' -TaskPath '\' -ErrorAction Stop
    } catch {
        $notFound = @('CmdletizationQuery_NotFound,Get-ScheduledTask', 'HRESULT 0x80041002,Get-ScheduledTask')
        if ($_.FullyQualifiedErrorId -in $notFound) { return $false }
        Write-UpdateLog "Cannot determine machine task state. Deferring Git: $($_.Exception.Message)"
        return $true
    }
    # Task Scheduler reports Running while the elevated script is waiting on the mutex.
    if ($machineTask.State -in 'Running', 'Queued') { return $true }
    if ($machineTask.State -ne 'Ready') { return $false }
    try {
        $info = $machineTask | Get-ScheduledTaskInfo -ErrorAction Stop
        if (-not $info) { throw 'Task run information unavailable.' }
    } catch {
        Write-UpdateLog "Cannot determine machine task timing. Deferring Git: $($_.Exception.Message)"
        return $true
    }
    # Cover the simultaneous trigger window and a contender that just timed out.
    if ($info.LastRunTime -ge $Now.AddHours(-2) -or
        ($info.NextRunTime -ge $Now.AddHours(-2) -and $info.NextRunTime -le $Now.AddMinutes(5))) {
        return $true
    }
    return ($info.LastTaskResult -eq 0 -and $info.LastRunTime -ge $Now.AddDays(-8) -and
        $info.NextRunTime -gt $Now -and $info.NextRunTime -le $Now.AddDays(8))
}

function Get-StoreVersions {
    $versions = @{}
    $lines = Invoke-Tool $winget (@('list') + $store + $common) @(0, $noUpdate, $noPackage) -Capture
    foreach ($line in $lines) {
        # WinGet lists the catalog product ID immediately before the installed version.
        if ($line -match '\s(?<id>[A-Z0-9]{12,14})\s+(?<version>\d+(?:\.\d+){1,3})(?:\s|$)') {
            $id = $Matches.id
            $version = [version]$Matches.version
            if ($versions.ContainsKey($id)) { $versions[$id] = $null }
            else { $versions[$id] = $version }
        }
    }
    $versions
}

$mutex = $null
$locked = $false
$script:writeLog = $false
try {
    $preflight = $Check -or -not $PSCmdlet.ShouldProcess('PC Helper user apps', 'Apply authorized updates')
    if (-not $preflight) {
        $null = New-Item -Path $logDir -ItemType Directory -Force
        $script:writeLog = $true
    }
    $mutex = Open-UpdaterMutex
    $timeout = if ($preflight) { [TimeSpan]::FromSeconds(60) } else { [TimeSpan]::FromMinutes(90) }
    Wait-UpdaterMutex $mutex $timeout { param($message) Write-UpdateLog $message }
    $locked = $true
    if (-not $preflight -and (Get-Item -LiteralPath $log).Length -ge 2MB) {
        Move-Item -LiteralPath $log -Destination "$log.previous" -Force
    }

    # 0x8A15002B is WinGet's "no applicable update" result.
    $noUpdate = [int]0x8A15002B
    $noPackage = [int]0x8A150014
    $common = @('--disable-interactivity')
    $store = @('--source', 'msstore')
    $steps = [ordered]@{
        'Grok CLI' = {
            $result = & $grok update --check --json
            $code = $LASTEXITCODE
            if ($code -ne 0) { throw 'Grok update check failed.' }
            $release = $result | ConvertFrom-Json
            if ($release.error -or $release.updateAvailable -isnot [bool] -or
                $release.currentVersion -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid Grok update response.' }
            Write-UpdateLog "Grok installed $($release.currentVersion), latest $($release.latestVersion)"
            $script:stepStatus = if ($release.updateAvailable) { 'Update available' } else { 'Already current' }
            if ($release.updateAvailable -and -not $preflight) {
                Invoke-Tool $grok @('update')
                $after = & $grok update --check --json
                $code = $LASTEXITCODE
                if ($code -ne 0) { throw 'Could not verify Grok after update.' }
                $after = $after | ConvertFrom-Json
                if ($after.error -or $after.currentVersion -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid Grok version after update.' }
                $script:stepStatus = if ([version]$after.currentVersion -gt [version]$release.currentVersion) { 'Updated' } else { 'Deferred' }
                Write-UpdateLog "Grok after updater: $($after.currentVersion)"
            }
        }
        'Antigravity CLI' = {
            Update-ReleaseCli 'Antigravity CLI' $agy 'google-antigravity/antigravity-cli' '' '^agy_cli_windows_x64\.zip$'
        }
        'Codex CLI' = {
            Update-ReleaseCli 'Codex CLI' $codex 'openai/codex' 'rust-v' '^codex-x86_64-pc-windows-msvc'
        }
        'OpenCode' = { Update-OpenCode }
        'Claude Code CLI' = {
            $installed = Read-ToolVersion $claude '^(\d+\.\d+\.\d+) \(Claude Code\)$'
            $channel = Get-ClaudeUpdateChannel
            $published = (Invoke-WebRequest -UseBasicParsing -Uri "https://downloads.claude.ai/claude-code-releases/$channel" -TimeoutSec 25).Content.Trim()
            if ($published -notmatch '^\d+\.\d+\.\d+$') {
                throw "Unexpected Claude Code $channel release version."
            }
            if ((Compare-AppVersion 'Claude Code CLI' $installed $published) -and -not $preflight) {
                Invoke-Tool $claude @('update')
                $after = Read-ToolVersion $claude '^(\d+\.\d+\.\d+) \(Claude Code\)$'
                if ([version]$after -gt [version]$installed) { $script:stepStatus = 'Updated' }
                else { $script:stepStatus = 'Deferred'; Write-UpdateLog 'Claude Code updater did not install the published release yet.' }
            }
        }
        'Herdr TUI' = {
            # Herdr's installer verifies the package. This task stays on the configured stable channel.
            $channelOutput = & $herdr channel show
            $code = $LASTEXITCODE
            $channel = ($channelOutput -join "`n").Trim()
            if ($code -ne 0 -or $channel -ne 'stable') {
                throw "Herdr channel is '$channel'. This task updates the stable installer only."
            }
            $installed = Read-ToolVersion $herdr '^herdr (\d+\.\d+\.\d+)$'
            $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/herdrdev/herdr/releases/latest' -Headers @{ Accept = 'application/vnd.github+json' } -TimeoutSec 25
            if ($release.draft -or $release.prerelease -or $release.tag_name -notmatch '^v(\d+\.\d+\.\d+)$') {
                throw 'No stable Herdr release found.'
            }
            $latest = $Matches[1]
            if ((Compare-AppVersion 'Herdr TUI' $installed $latest) -and -not $preflight) {
                Invoke-Tool $herdr @('update')
                $after = Read-ToolVersion $herdr '^herdr (\d+\.\d+\.\d+)$'
                if ([version]$after -gt [version]$installed) { $script:stepStatus = 'Updated' }
                else { $script:stepStatus = 'Deferred'; Write-UpdateLog 'Herdr updater did not install the published release yet.' }
            }
        }
        'cswap' = {
            # This copy is a standalone venv. On Windows, cswap upgrade only prints a command and exits 1.
            $installed = Read-ToolVersion $cswap '^cswap (\d+\.\d+\.\d+)$'
            $project = Invoke-RestMethod -Uri 'https://pypi.org/pypi/claude-swap/json' -TimeoutSec 25
            $latest = [string]$project.info.version
            if ($latest -notmatch '^\d+\.\d+\.\d+$') { throw 'Unexpected cswap release version.' }
            if ((Compare-AppVersion 'cswap' $installed $latest) -and -not $preflight) {
                Invoke-Tool $cswapPython @('-m', 'pip', 'install', '--upgrade', '--disable-pip-version-check', 'claude-swap')
                $after = Read-ToolVersion $cswap '^cswap (\d+\.\d+\.\d+)$'
                if ([version]$after -gt [version]$installed) { $script:stepStatus = 'Updated' }
                else { $script:stepStatus = 'Deferred'; Write-UpdateLog 'cswap did not reach the published release yet.' }
            }
        }
        'Microsoft Store (WinGet matches)' = {
            $arguments = @('upgrade') + $store + $common
            $report = Invoke-Tool $winget $arguments @(0, $noUpdate, $noPackage) -Capture
            $available = [bool]($report -match '^-{3,}\s*$')
            $script:stepStatus = if ($available) { 'Update available' } else { 'Already current' }
            if (-not $preflight) {
                $before = Get-StoreVersions
                Invoke-Tool $winget ($arguments + @('--all', '--silent', '--accept-source-agreements',
                    '--accept-package-agreements')) @(0, $noUpdate, $noPackage)
                $after = Get-StoreVersions
                $changed = @($before.Keys | Where-Object { $before[$_] -and $after[$_] -and $after[$_] -gt $before[$_] })
                foreach ($id in $changed) { Write-UpdateLog "Store package $id verified: $($before[$id]) -> $($after[$id])" }
                if ($changed.Count) { $script:stepStatus = 'Updated' }
                elseif ($available) { $script:stepStatus = 'Deferred' }
            }
        }
        'Git for Windows' = {
            $installed = Read-GitVersion
            $tag = (Invoke-WebRequest -UseBasicParsing -Uri 'https://gitforwindows.org/latest-tag.txt' -TimeoutSec 45).Content.Trim()
            if ($tag -notmatch '^v(\d+\.\d+\.\d+)\.windows\.(\d+)$') {
                throw 'Unexpected Git for Windows release tag.'
            }
            $latest = [version]("$($Matches[1]).$($Matches[2])")
            Write-UpdateLog "Git for Windows installed $installed, latest $latest"
            $script:stepStatus = if ($latest -gt $installed) { 'Update available' } else { 'Already current' }
            if ($latest -gt $installed -and -not $preflight) {
                if (Test-MachineGitOwnership) {
                    $script:stepStatus = 'Deferred'
                    Write-UpdateLog 'Git installation is handled by the elevated PC Helper Machine App Updates task.'
                } else {
                    $arguments = @('upgrade', '--id', 'Git.Git', '--exact', '--source', 'winget') + $common +
                        @('--silent', '--accept-source-agreements', '--accept-package-agreements')
                    Invoke-Tool $winget $arguments @(0, $noUpdate)
                    $after = Read-GitVersion
                    $script:stepStatus = if ($after -gt $installed) { 'Updated' } else { 'Deferred' }
                    Write-UpdateLog "Git after fallback: $after"
                }
            }
        }
        'WinGet desktop packages (report only)' = {
            # With no package selector or --all, upgrade lists candidates only.
            $report = Invoke-Tool $winget (@('upgrade', '--source', 'winget') + $common) @(0, $noUpdate, $noPackage) -Capture
            $script:stepStatus = if ($report -match '^-{3,}\s*$') { 'Update available' } else { 'Already current' }
        }
        'Chocolatey packages (report only)' = {
            $choco = Join-Path $env:ProgramData 'chocolatey\bin\choco.exe'
            $report = Invoke-Tool $choco @('outdated', '--limit-output', '--no-progress',
                '--source', 'https://community.chocolatey.org/api/v2/') @(0, 2) -Capture
            $script:stepStatus = if ($report -match '^[^|]+\|[^|]+\|[^|]+\|(?:true|false)$') { 'Update available' } else { 'Already current' }
        }
        'Notepad++ portable' = {
            Update-PortableRelease 'Notepad++' 'C:\Apps\Npp\notepad++.exe' 'notepad-plus-plus/notepad-plus-plus' 'npp.{0}.portable.x64.zip'
        }
        'HandBrake portable' = {
            Update-PortableRelease 'HandBrake' 'C:\Apps\HandBrake\HandBrake.exe' 'HandBrake/HandBrake' 'HandBrake-{0}-x86_64-Win_GUI.zip'
        }
        'MPC-BE portable' = {
            Update-PortableRelease 'MPC-BE' 'C:\Apps\MPC-BE\mpc-be64.exe' 'Aleksoid1978/MPC-BE' 'MPC-BE.{0}.x64.7z'
        }
        'Android Platform-Tools (report only)' = {
            $installed = Get-Content -LiteralPath 'C:\Apps\Platform-tools\source.properties' |
                Where-Object { $_ -match '^Pkg\.Revision=' } | ForEach-Object { ($_ -split '=', 2)[1].Trim() }
            $repository = Invoke-WebRequest -UseBasicParsing -Uri 'https://dl.google.com/android/repository/repository2-3.xml' -TimeoutSec 25
            [xml]$catalog = $repository.Content
            $package = $catalog.SelectSingleNode("//*[local-name()='remotePackage'][@path='platform-tools'][channelRef/@ref='channel-0']")
            if (-not $package) { throw 'Stable Android Platform-Tools package not found.' }
            $revision = $package.revision
            $available = '{0}.{1}.{2}' -f [int]$revision.major, [int]$revision.minor, [int]$revision.micro
            $null = Compare-AppVersion 'Android Platform-Tools' $installed $available
        }
    }
    $failed = $false
    $summary = [ordered]@{}
    foreach ($step in $steps.GetEnumerator()) {
        Write-UpdateLog "Starting $($step.Key)"
        $timer = [Diagnostics.Stopwatch]::StartNew()
        $script:stepStatus = 'Already current'
        try {
            & $step.Value
        } catch {
            $failed = $true
            $script:stepStatus = 'Failed'
            Write-UpdateLog "FAILED $($step.Key): $($_.Exception.Message)"
        }
        $summary[$step.Key] = $script:stepStatus
        Write-UpdateLog ('{0}: {1} ({2:N1}s)' -f $step.Key, $script:stepStatus, $timer.Elapsed.TotalSeconds)
    }
    Write-UpdateLog ('Summary: ' + (($summary.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; '))
    $exitCode = [int]$failed
    Write-UpdateLog "Exit code: $exitCode"
    exit $exitCode
} catch {
    Write-UpdateLog "FAILED updater: $($_.Exception.Message)"
    Write-UpdateLog 'Exit code: 1'
    exit 1
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}
