# Run the same CLI used to refresh the plan, in an isolated working directory.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$root = Split-Path -Parent $PSScriptRoot
$project = Join-Path $root 'resolve'
$temp = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid()))
Push-Location $temp
try {
    $source = @'
{
  "targets": { "Editor": { "Tools": "[1.0]" }, "Builder": { "Runtime": "[2.4,4.0)" } },
  "packages": [
    { "id": "Tools", "version": "1.0", "requires": { "Runtime": "[2.0,3.0)" } },
    { "id": "Runtime", "version": "2.2.0", "preferred": true },
    { "id": "Runtime", "version": "2.5.0" },
    { "id": "Runtime", "version": "3.1.0" }
  ]
}
'@
    Set-Content dependencies.json $source
    dotnet run --project $project --no-build
    if ($LASTEXITCODE) { throw 'Expected a compatible plan.' }
    $lock = Get-Content dependencies.lock.json -Raw
    $targets = ($lock | ConvertFrom-Json).targets
    if ($targets.Editor.versions.Runtime -ne '2.5.0' -or $targets.Builder.versions.Runtime -ne '2.5.0' -or
        $targets.Builder.versions.Tools -or !$targets.Editor.versions.Tools) {
        throw 'Targets must agree on shared versions and include only their own dependencies.'
    }

    Set-Content dependencies.json $source.Replace('[2.4,4.0)', '[3.0,4.0)')
    $message = dotnet run --project $project --no-build 2>&1
    if (!$LASTEXITCODE -or ($message -join '') -notmatch 'Runtime' -or (Get-Content dependencies.lock.json -Raw) -cne $lock) {
        throw 'A conflict must identify the dependency and leave the working lock intact.'
    }

    # A second consumer narrows the real SDK range. Resolve and apply that plan
    # with both installers replaced, including a simulated restart.
    $inputCatalog = Get-Content (Join-Path $root 'dependencies.json') -Raw | ConvertFrom-Json -AsHashtable
    $inputCatalog.targets['Example.Editor'] = @{ 'Unreal.Toolchain' = '[5.9]'; WindowsSDK = '[10.0.22621]' }
    $inputCatalog | ConvertTo-Json -Depth 8 | Set-Content dependencies.json
    dotnet run --project $project --no-build
    if ($LASTEXITCODE) { throw 'Expected a compatible alternative SDK.' }
    foreach ($file in 'provision-workstation.ps1', 'read-plan.ps1') {
        Copy-Item (Join-Path $root $file) .
    }
    Set-Content packages.psd1 "@{ 'Example.Editor' = 'Example'; 'Microsoft.VisualStudio.Community' = 'Unreal' }"
    Set-Content install-visual-studio.ps1 @'
param([switch]$Inspect, $Plan)
if ($Plan.versions.WindowsSDK -ne '10.0.22621.0') { throw 'Wrong shared SDK.' }
if ($Inspect) { return }
$calls.Add('VS')
[pscustomobject]@{State=$outcome; Detail='Simulated'}
'@
    $calls = [Collections.Generic.List[string]]::new()
    function winget.exe { $calls.Add($args[4]); $global:LASTEXITCODE = 0 }
    $outcome = 'Pending'
    & ./provision-workstation.ps1 -Only Example.Editor
    if ($LASTEXITCODE -ne 2 -or ($calls -join ',') -ne 'VS') { throw 'A dependent ran too soon.' }
    $calls.Clear()
    $outcome = 'Installed'
    & ./provision-workstation.ps1 -Profile Example,Unreal
    if ($LASTEXITCODE -or ($calls -join ',') -ne 'VS,Example.Editor') { throw 'Expected one shared toolchain first.' }
    Write-Host 'Resolution tests passed.'
} finally {
    Pop-Location
    Remove-Item -LiteralPath $temp -Recurse -Force
}
