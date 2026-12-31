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
    if ($package -eq 'OpenAI.Codex') { throw 'WinGet must not install Codex CLI.' }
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

# Only dependency order matters for otherwise independent applications.
function Assert-Members([string[]] $Expected) {
    if ((($calls | Sort-Object) -join ',') -cne (($Expected | Sort-Object) -join ',')) {
        throw "Expected exactly [$Expected], got [$calls]."
    }
    $calls.Clear()
}

$oldPath = $env:PATH
New-Item -ItemType Directory -Path $temp | Out-Null
Push-Location ([IO.Path]::GetTempPath())
try {
    $env:PATH = $temp
    foreach ($file in 'installers.ps1', 'provision-workstation.ps1', 'install-wsl.ps1',
        'read-plan.ps1', 'catalog.json', 'catalog.lock.json') {
        Copy-Item -LiteralPath (Join-Path $root $file) -Destination $temp
    }
    Set-Content (Join-Path $temp 'install-visual-studio.ps1') @'
param([switch] $Inspect, $Plan, $PackageId)
if ($Inspect) {
    if ($vsFailure) { throw 'Incompatible toolchain' }
    return
}
$calls.Add($PackageId)
[pscustomobject]@{State='Installed';Detail=''}
'@
    Set-Content (Join-Path $temp 'install-decoy.ps1') 'throw "Unexpected file discovery"'
    Set-Content (Join-Path $temp 'install-codex.ps1') @'
param([switch] $Inspect)
if ($Inspect) { return }
$calls.Add('OpenAI.Codex')
[pscustomobject]@{ State = 'Installed'; Detail = 'Simulated' }
'@

    $catalog = Get-Content (Join-Path $temp 'catalog.json') -Raw | ConvertFrom-Json
    $read = Join-Path $temp 'read-plan.ps1'
    $vs = 'Microsoft.VisualStudio.Community'
    $bare = & $read -Only $vs
    $tools = & $read -Only Unreal.Toolchain
    if ($bare.Id -ne $vs -or $bare.Components.Count -or $tools.Id -ne $vs -or $tools.Components.Count -ne 9) {
        throw 'Expected the plain IDE and the complete toolchain to be independently selectable.'
    }
    $sdk = & $read -Only WindowsSDK
    $compiler = & $read -Only MSVC
    if ($sdk.Components.Count -ne 1 -or $compiler.Components.Count -ne 2) { throw 'Requested extra components.' }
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
    & $runner -Profile Gaming
    Assert-Members $catalog.profiles.Gaming
    & $runner -Only OpenAI.Codex
    Assert-Calls OpenAI.Codex
    & $runner -Only OpenAI.ChatGPT
    Assert-Calls OpenAI.ChatGPT
    & $runner -Profile Development,Unreal
    $expected = $catalog.profiles.Development + $catalog.profiles.Unreal | Sort-Object -Unique
    Assert-Members (($expected -ne 'Unreal.Toolchain') + $vs)
    & $runner -Only $vs,MSVC,Unreal.Toolchain,WindowsSDK
    Assert-Calls $vs
    & $runner -Profile Containers
    Assert-Calls WSL,Docker.DockerDesktop
    & $runner -Only WSL,Docker.DockerDesktop
    Assert-Calls WSL,Docker.DockerDesktop
    & $runner -Only WSL
    Assert-Calls WSL

    & $runner
    if ($LASTEXITCODE -ne 0) { throw 'Expected full provisioning to succeed.' }
    $plan = Get-Content (Join-Path $temp 'catalog.lock.json') -Raw | ConvertFrom-Json
    Assert-Members ($plan.packages | Where-Object { !$_.via }).id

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
    Assert-Members WSL,WSL,EnablePlatform,Git.Git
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

    Add-Content (Join-Path $temp 'catalog.json') ' '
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
& (Join-Path $PSScriptRoot 'test-codex.ps1')
Write-Host 'Provisioning tests passed.'
exit 0
