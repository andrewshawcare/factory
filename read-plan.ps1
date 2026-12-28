param([string[]] $Profile, [string[]] $Only, [switch] $List)

$ErrorActionPreference = 'Stop'
$source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'catalog.json')).Replace("`r`n", "`n")
$sha = [Security.Cryptography.SHA256]::Create()
try {
    $digest = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($source))).Replace('-', '')
} finally {
    $sha.Dispose()
}
$plan = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot 'catalog.lock.json') | ConvertFrom-Json
if ($digest -ne $plan.sourceSha256) {
    throw 'Stale dependency plan. Run dotnet run --project resolve in the repository and review the changes.'
}

$profiles = ($source | ConvertFrom-Json).profiles
$names = $profiles.PSObject.Properties.Name
$packages = $plan.packages
if ($List) {
    foreach ($name in $names) { Write-Output ("${name}: " + ($profiles.$name -join ', ')) }
    Write-Output ('Available with -Only: ' + (($packages.id | Sort-Object) -join ', '))
    return
}

$requested = if ($Only) {
    $Only
} else {
    if (!$Profile) { $Profile = $names }
    foreach ($name in $Profile) {
        if ($name -notin $names) { throw "Unknown profile '$name'. Use -List to see profiles." }
        $profiles.$name
    }
}

# NuGet places prerequisites first. Walk backwards once to mark exactly the
# packages reachable from this request, even when several profiles share them.
$selected = @{}
foreach ($id in $requested) {
    if ($id -notin $packages.id) { throw "Unknown item '$id'. Use -List to see IDs." }
    $selected[$id] = $true
}
for ($i = $packages.Count - 1; $i -ge 0; $i--) {
    $item = $packages[$i]
    if ($selected[$item.id]) {
        foreach ($dep in $item.requires) { $selected[$dep] = $true }
    }
}

# Packages supplied by one installer share a step, a result and a retry.
$steps = [ordered]@{}
$owners = @{}
foreach ($item in $packages) {
    if (!$selected[$item.id]) { continue }
    $id = $item.id
    if (!$item.via) {
        $steps[$id] = [pscustomobject]@{
            Id = $id; Installer = $item.installer; Version = $item.version; Note = $item.note
            Versions = @{}; Components = @(); Requires = @(); Members = @()
        }
    }
    $owner = if ($item.via) { $item.via } else { $id }
    $step = $steps[$owner]
    if (!$step -or $owners.ContainsKey($id)) { throw "Invalid installer order for $id." }
    $owners[$id] = $owner
    $step.Members += $id
    if ($item.via) {
        $step.Versions[$id] = $item.version
        $step.Components += $item.components
    }
    foreach ($dep in $item.requires) {
        $provider = $owners[$dep]
        if (!$provider) { throw "Missing or out-of-order dependency $dep for $id." }
        if ($provider -ne $owner -and $provider -notin $step.Requires) { $step.Requires += $provider }
    }
}
foreach ($id in $selected.Keys) {
    if (!$owners.ContainsKey($id)) { throw "Missing package $id in the lockfile." }
}
$steps.Values
