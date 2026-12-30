# Resolve isolated catalogs with the same CLI that generates the committed plan.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$root = Split-Path -Parent $PSScriptRoot
$project = Join-Path $root 'resolve'
$oldPath = $env:PATH
$temp = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid()))

function Resolve-Catalog($Catalog, $ExpectedError) {
    $Catalog | ConvertTo-Json -Depth 12 | Set-Content catalog.json
    $message = dotnet run --project $project --no-build 2>&1
    if (!$ExpectedError) {
        if ($LASTEXITCODE) { throw "Resolution failed: $message" }
    } elseif (!$LASTEXITCODE -or ($message -join '') -notmatch $ExpectedError -or
        (Get-Content catalog.lock.json -Raw) -cne $lock) {
        throw "Expected '$ExpectedError' and an unchanged lock. Received: $message"
    }
}

Push-Location $temp
try {
    # A catalog of ordinary WinGet apps needs only profiles. Shared IDs resolve once.
    $apps = @{ profiles = @{ First = @('Example.App'); Second = @('Example.App') } }
    Resolve-Catalog $apps
    $lock = Get-Content catalog.lock.json -Raw
    $plan = ($lock | ConvertFrom-Json).packages
    if ($plan.Count -ne 1 -or $plan[0].id -cne 'Example.App' -or $plan[0].version) {
        throw 'Expected one unversioned app shared across profiles.'
    }
    $apps.profiles.Second = @('example.app')
    Resolve-Catalog $apps 'unique'
    $apps.profiles.Second = @('Example.App --override')
    Resolve-Catalog $apps 'package ID'
    $apps.profiles.Second = @('Unknown')
    Resolve-Catalog $apps 'WinGet package ID'
    $apps.profiles.Second = @()
    Resolve-Catalog $apps 'profile'

    $packages = @{
        Editor = @{ requires = @{ Runtime = '[2.0,3.0)' } }
        Builder = @{ requires = @{ Runtime = '[2.4,4.0)' } }
        Runtime = @{ installer = 'wsl'; options = @(
            @{ version = '2.2.0'; preferred = $true }
            @{ version = '2.5.0' }
            @{ version = '3.1.0' }
        ) }
    }
    $example = @{ profiles = @{ Example = @('Editor', 'Builder') }; packages = $packages }
    Resolve-Catalog $example
    $lock = Get-Content catalog.lock.json -Raw
    $plan = ($lock | ConvertFrom-Json).packages
    if ($plan.Count -ne 3 -or $plan[0].id -ne 'Runtime' -or $plan[0].version -ne '2.5.0' -or
        (($plan[1..2].id | Sort-Object) -join ',') -ne 'Builder,Editor' -or $plan[1].version -or $plan[2].version) {
        throw 'Expected one compatible runtime first and two unversioned WinGet apps.'
    }

    $packages.Builder.requires.Runtime = '[3.0,4.0)'
    Resolve-Catalog $example 'Unable to resolve dependencies|Runtime'
    $packages.Builder.requires = @{ 'Missing.App' = '*' }
    Resolve-Catalog $example 'unknown package Missing.App'
    $packages.Builder.requires = @{ Editor = '[1.0]' }
    Resolve-Catalog $example 'unversioned'
    $packages.Builder.requires = @{ Editor = '*' }
    $packages.Editor.requires.Builder = '*'
    Resolve-Catalog $example 'cycle|circular'

    # Add a second SDK consumer to the real graph. Only the installers are simulated.
    $real = Get-Content (Join-Path $root 'catalog.json') -Raw | ConvertFrom-Json -AsHashtable
    $real.profiles.Example = @('Example.Editor')
    $real.packages['Example.Editor'] = @{ requires = @{ 'Unreal.Toolchain' = '[5.9]'; WindowsSDK = '[10.0.22621]' } }
    # The shared installer must wait for prerequisites of its components too.
    $real.packages.'Unreal.Toolchain'.requires['Example.Editor'] = '*'
    Resolve-Catalog $real 'cycle|circular'
    $real.packages.'Unreal.Toolchain'.requires.Remove('Example.Editor')
    $real.packages.'Unreal.Toolchain'.requires['OpenJS.NodeJS.LTS'] = '*'
    Resolve-Catalog $real
    foreach ($file in 'provision-workstation.ps1', 'read-plan.ps1', 'installers.ps1') {
        Copy-Item -LiteralPath (Join-Path $root $file) .
    }
    $env:PATH = $temp.FullName
    Set-Content install-visual-studio.ps1 @'
param($PackageId, $Plan, [switch]$Inspect)
if ($PackageId -ne 'Microsoft.VisualStudio.Community' -or $Plan.versions.WindowsSDK -ne '10.0.22621.0') {
    throw 'Expected the shared SDK in Visual Studio Community.'
}
if ($Inspect) { return }
$calls.Add('VS')
[pscustomobject]@{ State = $outcome; Detail = 'Simulated' }
'@
    $calls = [Collections.Generic.List[string]]::new()
    function winget.exe { $calls.Add($args[[array]::IndexOf($args, '--id') + 1]); $global:LASTEXITCODE = 0 }
    $outcome = 'Pending'
    & ./provision-workstation.ps1 -Only Example.Editor
    if ($LASTEXITCODE -ne 2 -or ($calls -join ',') -ne 'OpenJS.NodeJS.LTS,VS') { throw 'A dependent ran too soon.' }
    $outcome = 'Installed'
    foreach ($selection in 'Example.Editor', @('Example.Editor', 'Unreal.Toolchain')) {
        $calls.Clear()
        & ./provision-workstation.ps1 -Only $selection
        if ($LASTEXITCODE -or ($calls -join ',') -ne 'OpenJS.NodeJS.LTS,VS,Example.Editor') {
            throw 'Expected one toolchain between its prerequisite and its consumer.'
        }
    }
    Write-Host 'Resolution tests passed.'
} finally {
    $env:PATH = $oldPath
    Pop-Location
    Remove-Item -LiteralPath $temp -Recurse -Force
}
