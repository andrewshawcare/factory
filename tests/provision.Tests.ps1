# Exercise the actual entry point from an unrelated directory, with an
# isolated PATH, a stand-in for Visual Studio and no real installer access.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$temp = Join-Path ([IO.Path]::GetTempPath()) ("Factory " + [guid]::NewGuid())
$runner = Join-Path $temp 'provision-workstation.ps1'
$calls = New-Object 'System.Collections.Generic.List[string]'
$wingetCode = 0

function winget.exe {
    $package = $args[4]
    if (($args -join ' ') -ne "install --source winget --id $package --exact --silent --no-upgrade") {
        throw "Unexpected WinGet request: $args"
    }
    $calls.Add($package)
    $global:LASTEXITCODE = $wingetCode
}
function wsl.exe {
    if (($args -join ' ') -ne '--install --no-distribution') { throw "Unexpected WSL request: $args" }
    $calls.Add('WSL')
    $global:LASTEXITCODE = 0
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
    foreach ($file in 'packages.psd1', 'provision-workstation.ps1', 'install-wsl.ps1') {
        Copy-Item -LiteralPath (Join-Path $root $file) -Destination $temp
    }
    Set-Content (Join-Path $temp 'install-visual-studio.ps1') 'param($PackageId) $calls.Add($PackageId)'
    Set-Content (Join-Path $temp 'install-decoy.ps1') 'throw "Unexpected file discovery"'

    $catalog = Import-PowerShellDataFile -LiteralPath (Join-Path $temp 'packages.psd1')
    $listing = & $runner -List
    if (!($listing -match 'Git.Git')) { throw 'Missing catalog listing.' }
    foreach ($invalid in @(@{ Only = 'Git.Git', 'Unknown' }, @{ Profile = 'Development', 'Unknown' })) {
        $rejected = $false
        try { & $runner @invalid } catch { $rejected = $_.Exception.Message -like 'Unknown *' }
        if (!$rejected) { throw 'An invalid selection must be rejected before any installation.' }
    }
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
    Assert-Calls (@('WSL') + @($catalog.Keys | Sort-Object))

    $wingetCode = -1978335135
    & $runner -Only Git.Git
    if ($LASTEXITCODE -ne 0) { throw 'A normal skip must succeed.' }
    Assert-Calls Git.Git
} finally {
    $env:PATH = $oldPath
    Pop-Location
    Remove-Item -LiteralPath $temp -Recurse -Force
}
Write-Host 'Provisioning tests passed.'
exit 0
