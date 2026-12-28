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
. (Join-Path $PSScriptRoot 'installers.ps1')
$steps = @(& (Join-Path $PSScriptRoot 'read-plan.ps1') -Profile $Profile -Only $Only -List:$List)
if ($List) { $steps; exit 0 }
if (!$steps.Count) { throw 'No packages selected.' }

# Finish all read-only inspections before starting any installer. A null
# result means the step needs work. Keep ready and pending results.
$checked = @{}
if (!$WhatIfPreference) {
    Assert-Installers $steps
    try {
        foreach ($step in $steps) { $checked[$step.Id] = Invoke-Installer $step -Inspect }
    } catch {
        Write-Error "Preflight failed for $($step.Id). No changes made. $($_.Exception.Message)" -ErrorAction Continue
        exit 1
    }
}

$ready = @{}
$results = foreach ($step in $steps) {
    $id = $step.Id
    $blocked = @($step.Requires | Where-Object { !$ready[$_] })
    try {
        if (!$WhatIfPreference -and $blocked.Count) {
            $result = [pscustomobject]@{ State = 'Deferred'; Detail = "Requires $($blocked -join ', ')." }
        } elseif (!$PSCmdlet.ShouldProcess($id, (Get-InstallAction $step))) {
            if ($WhatIfPreference) { continue }
            $result = [pscustomobject]@{ State = 'Deferred'; Detail = 'Declined.' }
        } elseif ($checked[$id]) {
            $result = $checked[$id]
        } else {
            $result = Invoke-Installer $step
        }
    } catch {
        $result = [pscustomobject]@{ State = 'Failed'; Detail = $_.Exception.Message }
    }
    $ready[$id] = $result.State -in 'Present', 'Installed'
    [pscustomobject]@{ Target = $id; State = $result.State; Detail = $result.Detail; Retry = $step.Members }
}

if ($WhatIfPreference) { exit 0 }
$results | Format-Table State, Target, Detail -Wrap -AutoSize | Out-Host
$retry = @($results | Where-Object { $_.State -notin 'Present', 'Installed' })
if (!$retry.Count) { exit 0 }

Write-Host ("Retry in PowerShell: & '{0}' -Only {1}" -f $PSCommandPath.Replace("'", "''"), ($retry.Retry -join ','))
if ($retry.State -contains 'Failed') { exit 1 }
exit 2
