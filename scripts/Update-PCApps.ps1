#Requires -Version 5.1
# Entrypoint for the PC Helper App Updates user task. Use -Check to report available updates.
[CmdletBinding()]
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

function Write-UpdateLog([string]$Message) {
    $line = '{0:yyyy-MM-dd HH:mm:ss zzz} {1}' -f [DateTimeOffset]::Now, $Message
    Write-Host $line
    if (-not $Check) { Add-Content -LiteralPath $log -Value $line -Encoding UTF8 }
}

function Invoke-Tool([string]$File, [string[]]$Arguments, [int[]]$SuccessCodes = @(0)) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { throw "Missing executable: $File" }
    # Native stderr often carries progress or version messages.
    $ErrorActionPreference = 'Continue'
    & $File @Arguments 2>&1 | ForEach-Object {
        Write-UpdateLog "$_"
        if ("$_" -match 'Successfully installed|^Installed successfully') { $script:stepStatus = 'Updated' }
        if ("$_" -match '^\s*[1-9]\d* upgrades? available\.|^[^|]+\|[^|]+\|[^|]+\|(?:true|false)$') {
            $script:stepStatus = 'Update available'
        }
        if ("$_" -match 'No (applicable|available) upgrade|No installed package found matching input criteria') {
            $script:stepStatus = 'Already current'
        }
    }
    $code = $LASTEXITCODE
    if ($code -notin $SuccessCodes) { throw ('{0} exited with 0x{1:X8}' -f $File, [int]$code) }
}

function Test-ArchiveEntries([string]$Tar, [string]$Archive) {
    $names = @(& $Tar -tf $Archive)
    if ($LASTEXITCODE -ne 0 -or -not $names.Count) { throw 'Could not list archive entries.' }
    $types = @(& $Tar -tvf $Archive)
    if ($LASTEXITCODE -ne 0 -or $types.Count -ne $names.Count -or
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
    $result = (& $File --version | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $result -notmatch '^(?:codex-cli\s+)?v?(\d+\.\d+\.\d+)$') {
        throw "Unexpected CLI version from $File."
    }
    $Matches[1]
}

function Read-ToolVersion([string]$File, [string]$Pattern) {
    $result = (& $File --version | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $result -notmatch $Pattern) {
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
    if ((Compare-AppVersion $Name $installed $latest) -and -not $Check) {
        Invoke-Tool $File @('update')
        $after = Read-CliVersion $File
        if ([version]$after -gt [version]$installed) { $script:stepStatus = 'Updated' }
        else { $script:stepStatus = 'Deferred'; Write-UpdateLog 'Vendor updater did not install the published release yet.' }
    }
}

function Get-OpenCodeVersion([string]$File) {
    $version = (& $File --version | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $version -notmatch '^(?:opencode\s+)?v?(\d+\.\d+\.\d+)$') {
        throw "Could not determine OpenCode version from $File"
    }
    [version]$Matches[1]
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

function Update-PortableRelease([string]$Name, [string]$File, [string]$Repository, [string]$AssetPattern) {
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repository/releases/latest" -TimeoutSec 25
    if (-not $release -or $release.draft -or $release.prerelease) { throw "No stable release found for $Name." }
    $latest = $release.tag_name -creplace '^v', ''
    $installed = Get-PortableVersion $File
    if (-not (Compare-AppVersion $Name $installed $latest)) { return }

    $assetName = $AssetPattern -f $latest
    $asset = @($release.assets | Where-Object name -ceq $assetName)
    $url = "https://github.com/$Repository/releases/download/$($release.tag_name)/$assetName"
    if ($asset.Count -ne 1 -or $asset[0].browser_download_url -cne $url -or
        $asset[0].digest -notmatch '^sha256:([0-9a-f]{64})$') {
        throw "Expected one official archive with a SHA-256 digest for $assetName."
    }
    $digest = $Matches[1]
    if ($Check) { return }

    $root = (Resolve-Path -LiteralPath (Split-Path -Parent $File)).ProviderPath
    $exe = Split-Path -Leaf $File
    $processName = [IO.Path]::GetFileNameWithoutExtension($exe)
    if (Get-Process -Name $processName -ErrorAction SilentlyContinue) {
        $script:stepStatus = 'Deferred'
        Write-UpdateLog "Deferred $Name because it is running."
        return
    }
    $stage = Join-Path $root ('.pc-helper-update-' + [guid]::NewGuid().ToString('N'))
    $backup = Join-Path $stage 'previous'
    $previous = Join-Path $root '.pc-helper-previous'
    $payload = Join-Path $stage 'payload'
    $null = New-Item -ItemType Directory -Path $stage,$backup,$payload
    $changes = [Collections.Generic.List[object]]::new()
    $keepStage = $false
    try {
        $archive = Join-Path $stage $assetName
        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $archive -TimeoutSec 300
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $digest) {
            throw "Archive SHA-256 mismatch for $Name."
        }
        $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
        Test-ArchiveEntries $tar $archive
        Invoke-Tool $tar @('-xf', $archive, '-C', $payload)
        $entries = @(Get-ChildItem -LiteralPath $payload -Recurse -Force)
        if ($entries | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }) {
            throw "Unexpected link in the $Name archive."
        }
        $candidate = @($entries | Where-Object { -not $_.PSIsContainer -and $_.Name -ieq $exe })
        if ($candidate.Count -ne 1) { throw "Expected one $exe in the archive." }
        $candidateRoot = $candidate[0].DirectoryName + '\'
        $candidateVersion = Get-PortableVersion $candidate[0].FullName
        if (($candidateVersion -replace '^(\d+\.\d+\.\d+)$', '$1.0') -ne
            ($latest -replace '^(\d+\.\d+\.\d+)$', '$1.0')) {
            throw "Expected $Name $latest, archive executable reports $candidateVersion."
        }
        if (Get-Process -Name $processName -ErrorAction SilentlyContinue) {
            $script:stepStatus = 'Deferred'
            Write-UpdateLog "Deferred $Name because it opened during staging."
            return
        }
        $files = @($entries | Where-Object {
            -not $_.PSIsContainer -and $_.FullName -ne $candidate[0].FullName -and
            $_.FullName.StartsWith($candidateRoot, [StringComparison]::OrdinalIgnoreCase)
        })
        # Commit the version-bearing binary last so interrupted runs can retry.
        $files += $candidate
        foreach ($item in $files) {
            $relative = $item.FullName.Substring($candidateRoot.Length)
            $target = Join-Path $root $relative
            $exists = Test-Path -LiteralPath $target
            $preserve = switch ($Name) {
                'Notepad++' { $relative -match '^plugins\\Config\\|^(?:userDefineLangs|themes)\\|^(?:config|contextMenu|langs|session|shortcuts|stylers|disableNppAutoUpdate|doLocalConf|userDefineLang)\.xml$' }
                'MPC-BE' { $relative -match '\.ini$' }
                default { $false }
            }
            if ($exists -and $preserve) {
                continue
            }
            # Never write through a junction or symlink in an existing portable install.
            for ($path = $target; $path -ne $root; $path = Split-Path -Parent $path) {
                if ((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    throw "Refusing to write through a link: $path"
                }
            }
            $null = New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force
            $saved = $null
            if ($exists) {
                $saved = Join-Path $backup $relative
                $null = New-Item -ItemType Directory -Path (Split-Path -Parent $saved) -Force
                [IO.File]::Replace($item.FullName, $target, $saved)
            } else {
                [IO.File]::Move($item.FullName, $target)
            }
            $changes.Add(@{ Target = $target; Previous = $saved })
        }
        if ((Get-PortableVersion $File) -ne $candidateVersion) {
            throw "$Name failed installed version verification."
        }
        $changes | Where-Object { -not $_.Previous } | ForEach-Object { $_.Target.Substring($root.Length + 1) } |
            Set-Content -LiteralPath (Join-Path $backup '.pc-helper-added-files.txt') -Encoding UTF8
        if (Test-Path -LiteralPath $previous) {
            $prior = Get-Item -LiteralPath $previous -Force
            if ($prior.FullName -ne $previous -or -not $prior.PSIsContainer -or
                ($prior.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                (Get-ChildItem -LiteralPath $previous -Recurse -Force |
                    Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint })) {
                throw "Unexpected prior backup path: $previous"
            }
            Remove-Item -LiteralPath $previous -Recurse -Force
        }
        Move-Item -LiteralPath $backup -Destination $previous
        $script:stepStatus = 'Updated'
    } catch {
        try {
            for ($index = $changes.Count - 1; $index -ge 0; $index--) {
                $change = $changes[$index]
                if ($change.Previous) { [IO.File]::Replace($change.Previous, $change.Target, $null) }
                else { Remove-Item -LiteralPath $change.Target }
            }
        } catch {
            $keepStage = $true
            Write-UpdateLog "Rollback incomplete for $Name. Previous files: $backup"
            throw
        }
        throw
    } finally {
        $cleanup = if ($keepStage) { @($payload, (Join-Path $stage $assetName)) } else { @($stage) }
        foreach ($path in $cleanup) {
            if (Test-Path -LiteralPath $path) {
                $resolved = (Resolve-Path -LiteralPath $path).ProviderPath
                if (-not $resolved.StartsWith($root + '\.pc-helper-update-', [StringComparison]::OrdinalIgnoreCase)) {
                    throw "Unexpected cleanup path: $resolved"
                }
                $item = Get-Item -LiteralPath $resolved -Force
                if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                    ($item.PSIsContainer -and (Get-ChildItem -LiteralPath $resolved -Recurse -Force |
                        Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }))) {
                    throw "Refusing to clean up a link under $resolved"
                }
                Remove-Item -LiteralPath $resolved -Recurse -Force
            }
        }
    }
}

function Update-OpenCode {
    $current = Get-OpenCodeVersion $openCode
    $headers = @{ Accept = 'application/vnd.github+json' }
    $releases = Invoke-RestMethod -Uri 'https://api.github.com/repos/anomalyco/opencode/releases?per_page=30' -Headers $headers -TimeoutSec 45
    $release = $releases | Where-Object {
        -not $_.draft -and -not $_.prerelease -and $_.tag_name -match '^v\d+\.\d+\.\d+$'
    } | Sort-Object { [version]$_.tag_name.Substring(1) } -Descending | Select-Object -First 1
    if (-not $release) { throw 'No stable OpenCode release found.' }
    $latest = [version]$release.tag_name.Substring(1)
    $script:stepStatus = if ($latest -gt $current) { 'Update available' } else { 'Already current' }
    Write-UpdateLog "OpenCode installed $current, newest stable release $latest"
    if ($Check -or $latest -le $current) { return }

    if (Get-Process -Name opencode -ErrorAction SilentlyContinue) {
        $script:stepStatus = 'Deferred'
        Write-UpdateLog 'OpenCode is running.'
        return
    }
    $assetName = switch ((Get-CimInstance Win32_Processor | Select-Object -First 1).Architecture) {
        9 { 'opencode-windows-x64-baseline.zip' }
        12 { 'opencode-windows-arm64.zip' }
        default { throw 'Unsupported CPU architecture for OpenCode.' }
    }
    $asset = @($release.assets | Where-Object name -eq $assetName)
    $expectedUrl = "https://github.com/anomalyco/opencode/releases/download/$($release.tag_name)/$assetName"
    if ($asset.Count -ne 1 -or $asset[0].browser_download_url -cne $expectedUrl -or
        $asset[0].digest -notmatch '^sha256:([0-9a-f]{64})$') {
        throw "Expected a single official archive with a SHA-256 digest for $assetName."
    }
    $expectedHash = $Matches[1]
    $folder = Split-Path -Parent $openCode
    $stage = Join-Path $folder ('.update-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -Path $stage -ItemType Directory
    $archive = Join-Path $stage $assetName
    $candidate = Join-Path $stage 'opencode.exe'
    $backup = Join-Path $stage 'opencode.exe.previous'
    $previous = "$openCode.previous"
    try {
        Invoke-WebRequest -UseBasicParsing -Uri $expectedUrl -OutFile $archive -TimeoutSec 300
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $expectedHash) {
            throw 'OpenCode archive SHA-256 mismatch.'
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($archive)
        try {
            $entry = @($zip.Entries | Where-Object Name -ceq 'opencode.exe')
            if ($entry.Count -ne 1) { throw 'Expected one opencode.exe in the archive.' }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry[0], $candidate)
        } finally {
            $zip.Dispose()
        }
        if ((Get-OpenCodeVersion $candidate) -ne $latest) { throw 'Downloaded OpenCode version does not match the release tag.' }
        if (Test-Path -LiteralPath $previous) {
            $prior = Get-Item -LiteralPath $previous -Force
            if ($prior.PSIsContainer -or ($prior.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw 'Unexpected OpenCode previous executable path.'
            }
        }
        [IO.File]::Replace($candidate, $openCode, $backup)
        try {
            if ((Get-OpenCodeVersion $openCode) -ne $latest) { throw 'Installed OpenCode version mismatch.' }
            Move-Item -LiteralPath $backup -Destination $previous -Force
        } catch {
            [IO.File]::Replace($backup, $openCode, $null)
            throw
        }
        $script:stepStatus = 'Updated'
    } finally {
        foreach ($file in @($archive, $candidate)) {
            if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
        }
        if (Test-Path -LiteralPath $backup) {
            Write-UpdateLog "OpenCode recovery executable retained at $backup"
        } else {
            Remove-Item -LiteralPath $stage
        }
    }
}

$mutex = [Threading.Mutex]::new($false, 'Local\PC Helper App Updates')
try {
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'Another update run is already active.' }
    if (-not $Check) {
        $null = New-Item -Path $logDir -ItemType Directory -Force
        if ((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -ge 2MB) {
            Move-Item -LiteralPath $log -Destination "$log.previous" -Force
        }
    }

    # 0x8A15002B is WinGet's "no applicable update" result.
    $noUpdate = [int]0x8A15002B
    $common = @('--disable-interactivity')
    $store = @('--source', 'msstore')
    $steps = [ordered]@{
        'Grok CLI' = {
            $result = & $grok update --check --json
            if ($LASTEXITCODE -ne 0) { throw 'Grok update check failed.' }
            $release = $result | ConvertFrom-Json
            if ($release.error -or $release.updateAvailable -isnot [bool]) { throw 'Invalid Grok update response.' }
            Write-UpdateLog "Grok installed $($release.currentVersion), latest $($release.latestVersion)"
            $script:stepStatus = if ($release.updateAvailable) { 'Update available' } else { 'Already current' }
            if ($release.updateAvailable -and -not $Check) {
                Invoke-Tool $grok @('update')
                $after = & $grok update --check --json
                if ($LASTEXITCODE -ne 0) { throw 'Could not verify Grok after update.' }
                $after = $after | ConvertFrom-Json
                if ($after.error -or -not $after.currentVersion) { throw 'Invalid Grok version after update.' }
                $script:stepStatus = if ($after.currentVersion -ne $release.currentVersion) { 'Updated' } else { 'Deferred' }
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
            if ((Compare-AppVersion 'Claude Code CLI' $installed $published) -and -not $Check) {
                Invoke-Tool $claude @('update')
                $after = Read-ToolVersion $claude '^(\d+\.\d+\.\d+) \(Claude Code\)$'
                if ([version]$after -gt [version]$installed) { $script:stepStatus = 'Updated' }
                else { $script:stepStatus = 'Deferred'; Write-UpdateLog 'Claude Code updater did not install the published release yet.' }
            }
        }
        'Herdr TUI' = {
            # Herdr's installer verifies the package. This task stays on the configured stable channel.
            $channel = (& $herdr channel show | Out-String).Trim()
            if ($LASTEXITCODE -ne 0 -or $channel -ne 'stable') {
                throw "Herdr channel is '$channel'. This task updates the stable installer only."
            }
            $installed = Read-ToolVersion $herdr '^herdr (\d+\.\d+\.\d+)$'
            $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/herdrdev/herdr/releases/latest' -Headers @{ Accept = 'application/vnd.github+json' } -TimeoutSec 25
            if ($release.draft -or $release.prerelease -or $release.tag_name -notmatch '^v(\d+\.\d+\.\d+)$') {
                throw 'No stable Herdr release found.'
            }
            $latest = $Matches[1]
            if ((Compare-AppVersion 'Herdr TUI' $installed $latest) -and -not $Check) {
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
            if ((Compare-AppVersion 'cswap' $installed $latest) -and -not $Check) {
                Invoke-Tool $cswapPython @('-m', 'pip', 'install', '--upgrade', '--disable-pip-version-check', 'claude-swap')
                $after = Read-ToolVersion $cswap '^cswap (\d+\.\d+\.\d+)$'
                if ([version]$after -gt [version]$installed) { $script:stepStatus = 'Updated' }
                else { $script:stepStatus = 'Deferred'; Write-UpdateLog 'cswap did not reach the published release yet.' }
            }
        }
        'Microsoft Store (WinGet matches)' = {
            $script:stepStatus = 'Already current'
            $arguments = @('upgrade') + $store + $common
            if (-not $Check) {
                $arguments += @('--all', '--silent', '--accept-source-agreements', '--accept-package-agreements')
            }
            Invoke-Tool $winget $arguments @(0, $noUpdate)
        }
        'Git for Windows' = {
            $version = (& $git --version | Out-String).Trim()
            if ($LASTEXITCODE -ne 0 -or $version -notmatch '^git version (\d+\.\d+\.\d+)\.windows\.(\d+)$') {
                throw 'Could not identify the installed Git for Windows version.'
            }
            $installed = [version]("$($Matches[1]).$($Matches[2])")
            $tag = (Invoke-WebRequest -UseBasicParsing -Uri 'https://gitforwindows.org/latest-tag.txt' -TimeoutSec 45).Content.Trim()
            if ($tag -notmatch '^v(\d+\.\d+\.\d+)\.windows\.(\d+)$') {
                throw 'Unexpected Git for Windows release tag.'
            }
            $latest = [version]("$($Matches[1]).$($Matches[2])")
            Write-UpdateLog "Git for Windows installed $installed, latest $latest"
            $script:stepStatus = if ($latest -gt $installed) { 'Update available' } else { 'Already current' }
            if ($latest -gt $installed -and -not $Check) {
                $machineTask = Get-ScheduledTask -TaskName 'PC Helper Machine App Updates' -TaskPath '\' -ErrorAction SilentlyContinue
                $info = if ($machineTask) { $machineTask | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue }
                $now = Get-Date
                if ($machineTask.State -eq 'Running' -or ($machineTask.State -eq 'Ready' -and $info -and
                    $info.LastTaskResult -eq 0 -and $info.LastRunTime -ge $now.AddDays(-8) -and
                    $info.NextRunTime -gt $now -and $info.NextRunTime -le $now.AddDays(8))) {
                    $script:stepStatus = 'Deferred'
                    Write-UpdateLog 'Git installation is handled by the elevated PC Helper Machine App Updates task.'
                } else {
                    $arguments = @('upgrade', '--id', 'Git.Git', '--exact', '--source', 'winget') + $common +
                        @('--silent', '--accept-source-agreements', '--accept-package-agreements')
                    Invoke-Tool $winget $arguments @(0, $noUpdate)
                    $after = (& $git --version | Out-String).Trim()
                    if ($LASTEXITCODE -ne 0) { throw 'Could not verify Git after update.' }
                    $script:stepStatus = if ($after -ne $version) { 'Updated' } else { 'Deferred' }
                    Write-UpdateLog "Git after fallback: $after"
                }
            }
        }
        'WinGet desktop packages (report only)' = {
            $script:stepStatus = 'Already current'
            # With no package selector or --all, upgrade lists candidates only.
            Invoke-Tool $winget (@('upgrade', '--source', 'winget') + $common) @(0, $noUpdate)
        }
        'Chocolatey packages (report only)' = {
            $script:stepStatus = 'Already current'
            $choco = Join-Path $env:ProgramData 'chocolatey\bin\choco.exe'
            Invoke-Tool $choco @('outdated', '--limit-output', '--no-progress',
                '--source', 'https://community.chocolatey.org/api/v2/') @(0, 2)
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
    if ($failed) { exit 1 }
    exit 0
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
