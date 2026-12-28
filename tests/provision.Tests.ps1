# Exercise the actual entry point from an unrelated directory, with an
# isolated PATH, a stand-in for Visual Studio and no real installer access.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$temp = Join-Path ([IO.Path]::GetTempPath()) ("Factory " + [guid]::NewGuid())
$runner = Join-Path $temp 'provision-workstation.ps1'
$calls = New-Object 'System.Collections.Generic.List[string]'
$wingetCode = 0
$platformState = 1
$wsl = @{ Version = '2.1.5.0' }
$updateVersion = '3.0.5.0'
$vsFailure = $false

function winget.exe {
    $package = $args[4]
    if (($args -join ' ') -ne "install --source winget --id $package --exact --silent --no-upgrade") {
        throw "Unexpected WinGet request: $args"
    }
    $calls.Add($package)
    $global:LASTEXITCODE = if ($package -eq 'Git.Git') { $wingetCode } else { 0 }
}
function Get-CimInstance($ClassName, $Filter) {
    switch ($ClassName) {
        'Win32_OptionalFeature' { $calls.Add('WSL'); @{ InstallState = $platformState } }
        'Win32_Service' { @{ StartMode = 'Manual' } }
        'Win32_ComputerSystem' { @{ HypervisorPresent = $true } }
        default { throw "Unexpected CIM query: $ClassName" }
    }
}
function wsl.exe {
    $global:LASTEXITCODE = 0
    switch ($args -join ' ') {
        '--install --no-distribution' { $calls.Add('EnablePlatform') }
        '--version' { "WSL: " + ($wsl.Version.ToCharArray() -join [char]0) }
        '--update' { $calls.Add('UpdateWSL'); $wsl.Version = $updateVersion }
        default { throw "Unexpected WSL request: $args" }
    }
}
function Assert-Calls([string[]] $Expected) {
    if (($calls -join ',') -cne ($Expected -join ',')) {
        throw "Expected [$Expected], got [$calls]."
    }
    $calls.Clear()
}

$oldPath = $env:PATH
New-Item -ItemType Directory -Path $temp | Out-Null
Push-Location ([IO.Path]::GetTempPath())
try {
    $env:PATH = $temp
    foreach ($file in 'packages.psd1', 'provision-workstation.ps1', 'install-wsl.ps1',
        'read-plan.ps1', 'dependencies.json', 'dependencies.lock.json') {
        Copy-Item -LiteralPath (Join-Path $root $file) -Destination $temp
    }
    Set-Content (Join-Path $temp 'install-visual-studio.ps1') @'
param([switch] $Inspect, $Plan)
if ($Inspect) {
    if ($vsFailure) { throw 'Incompatible toolchain' }
    return
}
$calls.Add('Microsoft.VisualStudio.Community')
[pscustomobject]@{State='Installed';Detail=''}
'@
    Set-Content (Join-Path $temp 'install-decoy.ps1') 'throw "Unexpected file discovery"'

    $catalog = Import-PowerShellDataFile -LiteralPath (Join-Path $temp 'packages.psd1')
    $targets = & (Join-Path $temp 'read-plan.ps1')
    foreach ($id in $targets.PSObject.Properties.Name) {
        if (!$catalog.ContainsKey($id)) { throw "Unknown dependency target $id." }
    }
    $listing = & $runner -List
    if (!($listing -match 'Git.Git')) { throw 'Missing catalog listing.' }
    foreach ($invalid in @(@{ Only = 'Git.Git', 'Unknown' }, @{ Profile = 'Development', 'Unknown' })) {
        $rejected = $false
        try { & $runner @invalid } catch { $rejected = $_.Exception.Message -like 'Unknown *' }
        if (!$rejected) { throw 'An invalid selection must be rejected before any installation.' }
    }
    & $runner -WhatIf
    if ($LASTEXITCODE -ne 0) { throw 'Preview failed.' }
    Assert-Calls @()

    & $runner -Only git.git,Git.Git,GitHub.cli
    Assert-Calls Git.Git,GitHub.cli
    & $runner -Profile Development,Unreal
    $expected = $catalog.Keys | Where-Object {
        $catalog[$_] -contains 'Development' -or $catalog[$_] -contains 'Unreal'
    } | Sort-Object
    Assert-Calls $expected
    & $runner -Profile Containers
    Assert-Calls (@('WSL') + @($catalog.Keys | Where-Object { $catalog[$_] -contains 'Containers' } | Sort-Object))
    & $runner -Only WSL
    Assert-Calls WSL

    & $runner
    if ($LASTEXITCODE -ne 0) { throw 'Expected full provisioning to succeed.' }
    Assert-Calls (@('WSL') + @($catalog.Keys | Sort-Object))

    $wingetCode = -1978335135
    & $runner -Only Git.Git
    if ($LASTEXITCODE -ne 0) { throw 'A normal skip must succeed.' }
    Assert-Calls Git.Git

    $wingetCode = -1978334963 # Installer conflict is distinct from a --no-upgrade skip.
    $retryMessage = & $runner -Only Git.Git,GitHub.cli 6>&1
    if (($retryMessage -join '') -notlike '* -Only Git.Git') { throw "Unexpected retry command: $retryMessage" }
    if ($LASTEXITCODE -ne 1) { throw 'The last success masked an earlier failure.' }
    Assert-Calls Git.Git,GitHub.cli

    $wingetCode = 0
    $platformState = 2
    $retryMessage = & $runner -Only Docker.DockerDesktop,Git.Git 6>&1
    if (($retryMessage -join '') -notlike '* -Only WSL,Docker.DockerDesktop') { throw "Unexpected retry command: $retryMessage" }
    if ($LASTEXITCODE -ne 2) { throw 'A restart must defer Docker even after WSL returns zero.' }
    Assert-Calls WSL,WSL,EnablePlatform,Git.Git
    $platformState = 1
    $wsl.Version = '2.0.0.0'
    & $runner -Only Docker.DockerDesktop
    if ($LASTEXITCODE -ne 0) { throw 'Docker should run after WSL reaches the minimum.' }
    Assert-Calls WSL,WSL,UpdateWSL,Docker.DockerDesktop
    & $runner -Only WSL
    Assert-Calls WSL
    $wsl.Version = 'unknown'
    & $runner -Only Docker.DockerDesktop,Git.Git 2>$null
    if ($LASTEXITCODE -ne 1) { throw 'A failed probe must block all changes.' }
    Assert-Calls WSL
    $vsFailure = $true
    & $runner -Only Git.Git,Microsoft.VisualStudio.Community 2>$null
    if ($LASTEXITCODE -ne 1) { throw 'The incompatible toolchain was missed.' }
    Assert-Calls @()
    & $runner -Only Git.Git
    Assert-Calls Git.Git

    Add-Content (Join-Path $temp 'dependencies.json') ' '
    $rejected = $false
    try { & $runner } catch { $rejected = $_.Exception.Message -like 'Stale dependency plan*' }
    if (!$rejected) { throw 'A stale lock must fail before any install.' }
    Assert-Calls @()
} finally {
    $env:PATH = $oldPath
    Pop-Location
    Remove-Item -LiteralPath $temp -Recurse -Force
}
& (Join-Path $PSScriptRoot 'test-visual-studio.ps1')
Write-Host 'Provisioning tests passed.'
exit 0
