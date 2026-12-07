[CmdletBinding()]
param(
    [string]$ProjectRoot
)

$ErrorActionPreference = 'Stop'
if (-not $ProjectRoot) { $ProjectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..\..')).Path }
$inventoryPath = Join-Path $ProjectRoot 'inventory\raw\inventory.json'
$profilePath = Join-Path $ProjectRoot 'inventory\PC_PROFILE.md'
$appsPath = Join-Path $ProjectRoot 'inventory\raw\desktop-apps.csv'
$storeAppsPath = Join-Path $ProjectRoot 'inventory\raw\store-apps.csv'
$driversPath = Join-Path $ProjectRoot 'inventory\raw\drivers.csv'
$devicesPath = Join-Path $ProjectRoot 'inventory\raw\hardware-devices.csv'
$servicesPath = Join-Path $ProjectRoot 'inventory\raw\services.csv'

$required = @($inventoryPath, $profilePath, $appsPath, $storeAppsPath, $driversPath, $devicesPath, $servicesPath)
$missing = @($required | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) })
if ($missing.Count -gt 0) {
    throw "Missing inventory output: $(($missing | Split-Path -Leaf) -join ', ')"
}

$raw = Get-Content -Raw -LiteralPath $inventoryPath -Encoding UTF8
$inventory = $raw | ConvertFrom-Json
foreach ($property in 'Metadata','System','Hardware','Storage','Network','Security','Software','Health','CollectionWarnings') {
    if ($null -eq $inventory.$property) {
        throw "inventory.json is missing required section: $property"
    }
}

$forbiddenPropertyNames = @(
    'Password','ProductKey','RecoveryKey','KeyProtector','SerialNumber',
    'MacAddress','IPAddress','DefaultGateway','DnsDomain','UserName','SID',
    'UninstallString','InstallLocation','PackageFullName'
)
foreach ($name in $forbiddenPropertyNames) {
    if ($raw -match ('"' + [regex]::Escape($name) + '"\s*:')) {
        throw "Privacy check failed: forbidden property '$name' is present."
    }
}
foreach ($path in $required) {
    $content = if ($path -eq $inventoryPath) { $raw } else { Get-Content -Raw -LiteralPath $path -Encoding UTF8 }
    if ($content -match 'S-1-5-21-\d' -or $content -match '[A-Z]:[/\\]+Users[/\\]+[^/\\<>%\[\]\s"]+') {
        throw "Privacy check failed in $(Split-Path -Leaf $path): user-specific identifier pattern is present."
    }
}

if ($inventory.Metadata.SchemaVersion -ne '1.0') {
    throw "Unexpected schema version: $($inventory.Metadata.SchemaVersion)"
}

[pscustomobject]@{
    Status = 'PASS'
    CollectedAt = $inventory.Metadata.CollectedAt
    IsAdministrator = $inventory.Metadata.IsAdministrator
    WarningCount = @($inventory.CollectionWarnings).Count
    DesktopAppCount = @($inventory.Software.DesktopApps).Count
    StoreAppCount = @($inventory.Software.StoreApps).Count
    HardwareDeviceCount = @($inventory.Hardware.Devices).Count
    Output = $profilePath
} | Format-List
