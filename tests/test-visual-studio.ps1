# Exercise the real selection and verification logic without running an installer.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$temp = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$subject = Join-Path $temp 'test copy.ps1'
$original = ${env:ProgramFiles(x86)}
$ids = @(
    'Microsoft.VisualStudio.Workload.NativeDesktop', 'Microsoft.VisualStudio.Workload.NativeGame'
    'Microsoft.VisualStudio.Workload.ManagedDesktop', 'Microsoft.VisualStudio.Component.VC.14.50.18.0.x86.x64'
    'Microsoft.VisualStudio.Component.VC.14.50.18.0.ATL', 'Microsoft.VisualStudio.Component.Windows11SDK.26100'
    'Microsoft.VisualStudio.Component.VC.Llvm.Clang', 'Microsoft.Component.CodeAnalysis.SDK'
    'Microsoft.Net.Component.4.8.TargetingPack'
)
function New-Instance($Id = 'A', $Packages = $ids, $Complete = $true, $Restart = $false) {
    $instance = @{
        instanceId = $Id
        installationPath = 'C:\Visual Studio'
        isComplete = $Complete
        isLaunchable = $Complete
        isRebootRequired = $Restart
        packages = @($Packages | ForEach-Object { @{ id = $_ } })
    }
    ConvertTo-Json -InputObject @($instance) -Depth 5 -Compress
}
function winget.exe {
    $fixture.Action += 'install'
    $options = $args[-1]
    if ($args -notcontains '--no-upgrade' -or $args -notcontains 'Test.Community' -or
        $options -notlike '*--wait*' -or $options -notlike '*--norestart*') { throw 'Bad bootstrapper options.' }
    foreach ($id in $ids) { if ($options -notlike "*--add $id*") { throw "Missing $id." } }
    $global:LASTEXITCODE = $fixture.Code
}
function Start-Process {
    param($FilePath, $WorkingDirectory, $ArgumentList, [switch]$Wait, [switch]$PassThru)
    $fixture.Action += 'modify'
    if (-not $Wait -or -not $PassThru -or $ArgumentList -like '*--wait*' -or
        $ArgumentList -notlike 'modify --installPath "C:\Visual Studio" *--norestart*') { throw 'Bad modify options.' }
    [pscustomobject]@{ ExitCode = $fixture.Code }
}
function Test-Case($Initial, $Expected, $Action = '', $Final = '[]', $Code = 0, $Probe = 0) {
    $fixture = @{ Initial = $Initial; Final = $Final; Code = $Code; Probe = $Probe; Action = ''; Reads = 0 }
    $failure = $null
    try { $result = @(& $subject -PackageId 'Test.Community') } catch { $failure = $_.Exception.Message }
    if ($failure) {
        if ($Expected -in 'Present', 'Installed', 'Pending' -or $failure -notlike "*$Expected*") { throw $failure }
    } elseif ($result.Count -ne 1 -or $result[0].State -ne $Expected -or -not $result[0].Detail) {
        throw "Expected one $Expected result. Got $result."
    }
    if ($fixture.Action -ne $Action) { throw "Expected '$Action'. Got '$($fixture.Action)'." }
}
try {
    ${env:ProgramFiles(x86)} = $temp
    $directory = Join-Path $temp 'Microsoft Visual Studio\Installer'
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    New-Item -ItemType File -Path (Join-Path $directory 'setup.exe') | Out-Null
    $source = Get-Content -LiteralPath (Join-Path $root 'install-visual-studio.ps1') -Raw
    Set-Content -LiteralPath $subject -Value $source.Replace('vswhere.exe', 'vswhere.ps1')
    Set-Content -LiteralPath (Join-Path $directory 'vswhere.ps1') -Value @'
$fixture.Reads++
if ($fixture.Reads -eq 1) { $fixture.Initial } else { $fixture.Final }
exit $fixture.Probe
'@
    $ready = New-Instance
    $partial = New-Instance -Packages $ids[0..7]
    Test-Case $ready 'Present'
    Test-Case '[]' 'Installed' 'install' $ready
    Test-Case $partial 'Installed' 'modify' $ready
    Test-Case $partial 'Pending' 'modify' (New-Instance 'B')
    Test-Case $partial 'Pending' 'modify' $ready 3010
    Test-Case $partial '740' 'modify' $ready 740
    Test-Case '[]' '3010' 'install' $ready 3010
    Test-Case '[]' '78' -Probe 78
    Test-Case '' 'invalid'
    Test-Case (New-Instance -Packages @()) 'packages'
    Test-Case (New-Instance -Complete $false) 'repair'
    Test-Case (New-Instance -Complete $false -Restart $true) 'Pending'
} finally {
    ${env:ProgramFiles(x86)} = $original
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
