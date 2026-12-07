<#
.SYNOPSIS
  Read-only one-screen PC status snapshot (standard user OK, no admin needed).
.DESCRIPTION
  Changes nothing. Values that require administrator rights report as
  "Unavailable". Never prints secrets, IPs, MACs, serials, or usernames.
  Rows that differ from the intentional posture carry Flag '!', and the last
  row summarizes how many items need attention.
  Compatible with Windows PowerShell 5.1 and PowerShell 7.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Get-PCStatus.ps1
.EXAMPLE
  pwsh -NoProfile -File scripts/Get-PCStatus.ps1 -AsJson
#>
[CmdletBinding()]
param([switch]$AsJson)

$ErrorActionPreference = 'Stop'
$NA = 'Unavailable'
$rows = @()
$attention = 0
function Add-Row {
  param($Check, $Result, $Flag = '')
  if ($Flag -ne '') { $script:attention++ }
  $script:rows += [pscustomobject]@{ Flag = $Flag; Check = $Check; Result = $Result }
}
function AttentionFlag { param($Bad) if ($Bad) { '!' } else { '' } }
function Get-RegValue {
  param($Path, $Name)
  try { (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name } catch { $null }
}

$os = try { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } catch { $null }
if ($os) {
  $cv = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
  Add-Row 'OS' ('{0}, {1}, build {2}.{3}' -f $os.Caption.Trim(), (Get-RegValue $cv 'DisplayVersion'),
    $os.BuildNumber, (Get-RegValue $cv 'UBR'))
  $up = (Get-Date) - $os.LastBootUpTime
  Add-Row 'Last boot / uptime' ('{0:yyyy-MM-dd HH:mm} ({1:N1} days)' -f $os.LastBootUpTime, $up.TotalDays)
} else { Add-Row 'OS' $NA; Add-Row 'Last boot / uptime' $NA }

$root = Split-Path -Parent $PSScriptRoot
$prof = Join-Path $root 'inventory\PC_PROFILE.md'
$invText = $NA
$invStale = $false
if (Test-Path -LiteralPath $prof) {
  try {
    $line = @(Get-Content -LiteralPath $prof -TotalCount 5 -ErrorAction Stop) -match '^Collected:' | Select-Object -First 1
    $dt = [datetime]$line.Replace('Collected:', '').Trim()
    $age = ((Get-Date) - $dt).Days
    $invText = '{0:yyyy-MM-dd} ({1} d ago)' -f $dt, $age
    if ($age -gt 30) { $invText += ' - STALE, refresh advised'; $invStale = $true }
  } catch { $invText = 'Present, date unreadable' }
} else { $invText = 'Missing - collect advised'; $invStale = $true }
Add-Row 'Inventory age' $invText (AttentionFlag $invStale)

$pend = @()
$pendUnknown = $false
foreach ($k in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
                 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')) {
  try {
    if (Test-Path -LiteralPath $k -ErrorAction Stop) { $pend += Split-Path -Leaf $k }
  } catch { $pendUnknown = $true }
}
try {
  $smKey = Get-Item -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction Stop
  if ($smKey.GetValue('PendingFileRenameOperations')) { $pend += 'PendingFileRenameOperations' }
} catch { $pendUnknown = $true }
if ($pend.Count -gt 0) { $pendText = $pend -join '; ' }
elseif ($pendUnknown) { $pendText = 'None confirmed; some markers Unavailable' }
else { $pendText = 'None detected' }
Add-Row 'Pending reboot' $pendText (AttentionFlag (($pend.Count -gt 0) -or $pendUnknown))

try {
  $av = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop |
    Select-Object -ExpandProperty displayName)
  $avText = if ($av.Count -eq 0) { 'None registered (expected: Defender removed intentionally)' } else { $av -join '; ' }
  Add-Row 'Antivirus' $avText (AttentionFlag ($av.Count -gt 0))
} catch { Add-Row 'Antivirus' $NA }

try {
  $bl = Get-BitLockerVolume -MountPoint 'C:' -ErrorAction Stop
  $blText = '{0} / protection {1} (expected: off, user declined)' -f $bl.VolumeStatus, $bl.ProtectionStatus
  Add-Row 'BitLocker C:' $blText (AttentionFlag ($bl.VolumeStatus -ne 'FullyDecrypted'))
} catch { Add-Row 'BitLocker C:' ('{0} (expected: off, user declined)' -f $NA) }

$disSR = Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore' 'DisableSR'
try { $rpCount = @(Get-ComputerRestorePoint -ErrorAction Stop).Count }
catch { $rpCount = $null }
$sr = if ($disSR -eq 1) { 'Disabled by policy (intentional)' } elseif ($null -ne $rpCount) { "Policy not set; restore points: $rpCount" } else { $NA }
Add-Row 'System Restore' $sr (AttentionFlag ($sr -notmatch 'Disabled'))

try {
  $fw = @(Get-NetFirewallProfile -ErrorAction Stop)
  $fwText = ($fw | ForEach-Object { '{0}:{1}' -f $_.Name, $_.Enabled }) -join ' '
  Add-Row 'Firewall' $fwText (AttentionFlag (@($fw | Where-Object { $_.Enabled -ne $true }).Count -gt 0))
} catch { Add-Row 'Firewall' $NA }

$sbText = $NA
try {
  if (Confirm-SecureBootUEFI -ErrorAction Stop) { $sbText = 'Enabled' } else { $sbText = 'Disabled' }
} catch {
  try {
    $sbReg = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -Name UEFISecureBootEnabled -ErrorAction Stop).UEFISecureBootEnabled
    if ($sbReg -eq 1) { $sbText = 'Enabled (registry)' } elseif ($sbReg -eq 0) { $sbText = 'Disabled (registry)' }
  } catch { $sbText = $NA }
}
Add-Row 'Secure Boot' $sbText

try {
  $d = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'" -ErrorAction Stop
  Add-Row 'Drive C: free' ('{0:N1} GB free of {1:N1} GB' -f ($d.FreeSpace / 1GB), ($d.Size / 1GB))
} catch { Add-Row 'Drive C: free' $NA }

try {
  $wu = Get-Service -Name wuauserv -ErrorAction Stop
  Add-Row 'Windows Update service' ('{0} / start {1}' -f $wu.Status, $wu.StartType)
} catch { Add-Row 'Windows Update service' $NA }

$svcStates = @()
foreach ($n in @('lfsvc', 'logi_lamparray_service', 'AISpeechService', 'SenaryAudioApp.Svc', 'UDCService', 'MDCoreSvc')) {
  try {
    $s = Get-Service -Name $n -ErrorAction Stop
    $svcStates += '{0}: {1}/{2}' -f $n, $s.Status, $s.StartType
  } catch {
    if ($_.FullyQualifiedErrorId -like 'NoServiceFoundForGivenName*') { $svcStates += ('{0}: not present' -f $n) }
    else { $svcStates += ('{0}: Unavailable' -f $n) }
  }
}
Add-Row 'Intentionally disabled svcs' ($svcStates -join '; ') (AttentionFlag (@($svcStates | Where-Object { $_ -notmatch 'Disabled|MDCoreSvc: not present' }).Count -gt 0))

$taskStates = @()
$taskBad = $false
foreach ($t in @('PC Helper App Updates', 'PC Helper Machine App Updates', 'Hermes OpenViking SSH Tunnel')) {
  try { $task = Get-ScheduledTask -TaskName $t -ErrorAction Stop }
  catch {
    if ($_.FullyQualifiedErrorId -like 'CmdletizationQuery_NotFound*') { $taskStates += ('{0}: not found' -f $t) }
    else { $taskStates += ('{0}: Unavailable' -f $t) }
    $taskBad = $true
    continue
  }
  try { $info = $task | Get-ScheduledTaskInfo -ErrorAction Stop }
  catch { $taskStates += ('{0}: {1}, last run Unavailable' -f $t, $task.State); $taskBad = $true; continue }
  $code = ([long]$info.LastTaskResult -band 0xFFFFFFFFL)
  $okWhileRunning = ($task.State -eq 'Running') -and ($code -eq 0x800710E0L -or $code -eq 0x41301L)
  if ($code -ne 0 -and -not $okWhileRunning) { $taskBad = $true }
  $taskStates += '{0}: {1}, last run {2}, result 0x{3:X8}' -f $t, $task.State, $info.LastRunTime, $info.LastTaskResult
}
Add-Row 'Scheduled tasks' ($taskStates -join '; ') (AttentionFlag $taskBad)

$script:rows += [pscustomobject]@{ Flag = (AttentionFlag ($attention -gt 0)); Check = 'Attention summary'; Result = ('{0} item(s) need attention' -f $attention) }
if ($AsJson) { $rows | ConvertTo-Json -Depth 3 }
else { $rows | Format-Table -AutoSize -Wrap }
