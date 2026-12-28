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
    Write-Host 'Resolution tests passed.'
} finally {
    Pop-Location
    Remove-Item -LiteralPath $temp -Recurse -Force
}
