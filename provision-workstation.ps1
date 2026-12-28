[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Profiles', PositionalBinding = $false)]
param(
    [Parameter(ParameterSetName = 'Profiles')]
    [ValidateNotNullOrEmpty()]
    [string[]] $Profile,

    [Parameter(ParameterSetName = 'Items')]
    [ValidateNotNullOrEmpty()]
    [string[]] $Only,

    [Parameter(ParameterSetName = 'List')]
    [switch] $List
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$catalog = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'packages.psd1')
$ids = @($catalog.Keys | Sort-Object)
$profiles = @($catalog.Values | ForEach-Object { $_ } | Sort-Object -Unique)
if (!$ids.Count -or !$profiles.Count) { throw 'The package catalog is empty.' }

if ($List) {
    foreach ($name in $profiles) {
        $members = $ids | Where-Object { $catalog[$_] -contains $name }
        Write-Output ("{0}: {1}" -f $name, ($members -join ', '))
    }
    Write-Output 'WSL is included with Docker Desktop and can be selected with -Only WSL.'
    exit 0
}

# Validate the entire request before running anything. Select from the catalog
# so IDs keep their exact spelling and overlapping profiles install each app once.
foreach ($name in $Profile) {
    if ($name -notin $profiles) { throw "Unknown profile '$name'. Use -List to see profiles." }
}
foreach ($name in $Only) {
    if ($name -ne 'WSL' -and $name -notin $ids) { throw "Unknown item '$name'. Use -List to see IDs." }
}

$selected = @(foreach ($id in $ids) {
    if ($Only) {
        if ($id -in $Only) { $id }
    } elseif (!$Profile -or ($catalog[$id] | Where-Object { $_ -in $Profile })) {
        $id
    }
})

$plans = & (Join-Path $PSScriptRoot 'read-plan.ps1')
$vsId = 'Microsoft.VisualStudio.Community'
$vsPlan = $plans.$vsId
$minimum = $plans.'Docker.DockerDesktop'.versions.WSL
$needsVs = @($selected | Where-Object { $_ -ne $vsId -and $plans.$_.components.Count })
if ($needsVs.Count) {
    $selected = @($vsId) + @($selected -ne $vsId)
}
$needsWsl = @($selected | Where-Object { $plans.$_.versions.WSL })
if ('WSL' -in $Only -or $needsWsl.Count) {
    $selected = @('WSL') + $selected
}
if (!$WhatIfPreference -and ($selected -ne 'WSL') -and !(Get-Command winget.exe -ErrorAction SilentlyContinue)) {
    throw 'WinGet is unavailable. Check App Installer registration and reopen PowerShell.'
}

# Probe every selected prerequisite before the first change. A null result
# means the installer has work to do. Preserve ready and reboot results.
$checked = @{}
if (!$WhatIfPreference) {
    try {
        if ($vsId -in $selected) {
            $checked[$vsId] = & (Join-Path $PSScriptRoot 'install-visual-studio.ps1') -Plan $vsPlan -Inspect
        }
        if ('WSL' -in $selected) {
            $checked['WSL'] = & (Join-Path $PSScriptRoot 'install-wsl.ps1') -Minimum $minimum -Inspect
        }
    } catch {
        Write-Error "Preflight failed. No changes made. $($_.Exception.Message)" -ErrorAction Continue
        exit 1
    }
}

function Install-App($Id) {
    winget.exe install --source winget --id $Id --exact --silent --no-upgrade | Out-Host
    $code = $LASTEXITCODE
    # WinGet uses 0x8A150061 for --no-upgrade skips, distinct from installer conflicts.
    if ($code -eq 0) { return [pscustomobject]@{ State = 'Installed'; Detail = '' } }
    if ($code -eq -1978335135) { return [pscustomobject]@{ State = 'Present'; Detail = '' } }
    if ($code -in -1978334967, -1978334966, -1978334965) {
        return [pscustomobject]@{ State = 'Pending'; Detail = "WinGet $code. Rerun after restarting Windows." }
    }
    throw "WinGet exited with code $code."
}

$ready = @{}
$results = foreach ($id in $selected) {
    $action = switch ($id) {
        'WSL' { "Check or enable WSL 2 ($minimum or later) without a Linux distribution" }
        'Docker.DockerDesktop' { 'Install if missing (installer accepts the Docker license and uses WSL 2)' }
        $vsId { "Check or add MSVC $($vsPlan.versions.MSVC) or newer in the same family and SDK $($vsPlan.versions.WindowsSDK)" }
        default { 'Install if missing' }
    }
    try {
        if (!$WhatIfPreference -and $id -in $needsWsl -and !$ready['WSL']) {
            $result = [pscustomobject]@{ State = 'Deferred'; Detail = 'Requires WSL 2.' }
        } elseif (!$WhatIfPreference -and $id -in $needsVs -and !$ready[$vsId]) {
            $result = [pscustomobject]@{ State = 'Deferred'; Detail = 'Requires the Visual Studio toolchain.' }
        } elseif (!$PSCmdlet.ShouldProcess($id, $action)) {
            if ($WhatIfPreference) { continue }
            $result = [pscustomobject]@{ State = 'Deferred'; Detail = 'Declined.' }
        } elseif ($checked[$id]) {
            $result = $checked[$id]
        } elseif ($id -eq 'WSL') {
            $result = & (Join-Path $PSScriptRoot 'install-wsl.ps1') -Minimum $minimum
        } elseif ($id -eq $vsId) {
            $result = & (Join-Path $PSScriptRoot 'install-visual-studio.ps1') -Plan $vsPlan
        } else {
            $result = Install-App $id
        }
    } catch {
        $result = [pscustomobject]@{ State = 'Failed'; Detail = $_.Exception.Message }
    }
    $ready[$id] = $result.State -in 'Present', 'Installed'
    [pscustomobject]@{ Target = $id; State = $result.State; Detail = $result.Detail }
}

if ($WhatIfPreference) { exit 0 }
$results | Format-Table State, Target, Detail -Wrap -AutoSize | Out-Host
$retry = @($results | Where-Object { $_.State -notin 'Present', 'Installed' })
if (!$retry.Count) { exit 0 }

Write-Host ("Retry in PowerShell: & '{0}' -Only {1}" -f $PSCommandPath.Replace("'", "''"), ($retry.Target -join ','))
if ($retry.State -contains 'Failed') { exit 1 }
exit 2
