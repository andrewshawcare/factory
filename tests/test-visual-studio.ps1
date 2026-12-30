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
$instancePath = Join-Path $temp 'Visual Studio'
$kitsRoot = Join-Path $temp 'Windows Kits\10'
function New-Plan($Components = @(), $Versions = @{}, $Version = '18.0') {
    [pscustomobject]@{ version = $Version; versions = [pscustomobject]$Versions; components = $Components }
}
$bundle = New-Plan $ids @{ MSVC = '14.50.35723'; WindowsSDK = '10.0.26100.0' }
$compiler = New-Plan $ids[3..4] @{ MSVC = '14.50.35723' }
$windows = New-Plan @($ids[5]) @{ WindowsSDK = '10.0.26100.0' }
$bare = New-Plan -Version '17.0'
function New-Instance($Id = 'A', $Packages = $ids, $Complete = $true, $Restart = $false) {
    $instance = @{
        instanceId = $Id
        installationPath = $instancePath
        isComplete = $Complete
        isLaunchable = $Complete
        isRebootRequired = $Restart
        packages = @($Packages | ForEach-Object { @{ id = $_ } })
    }
    ConvertTo-Json -InputObject @($instance) -Depth 5 -Compress
}
$registry = @{}
function Get-TestSdkValue($View, $Path, $Name) { $registry["$View\$Path\$Name"] }
Set-Alias -Name Get-SdkRegistryValue -Value Get-TestSdkValue
# Real directories and header files. Stand in for the version resource on cl.exe.
function Get-Item($LiteralPath) {
    if (!(Test-Path -LiteralPath $LiteralPath -PathType Leaf)) { return }
    $version = [version](Get-Content -LiteralPath $LiteralPath -Raw).Trim()
    @{ VersionInfo = @{
        ProductMajorPart = $version.Major
        ProductMinorPart = $version.Minor
        ProductBuildPart = $version.Build
        FileMajorPart = 19
    } }
}
function winget.exe {
    $fixture.Action += 'install'
    $options = $args[-1]
    if ($args -notcontains '--no-upgrade' -or $args -notcontains 'Test.Community' -or
        $options -ne "--quiet --wait --norestart$($fixture.Additions)") { throw "Bad bootstrapper options $options." }
    $global:LASTEXITCODE = $fixture.Code
}
function Start-Process {
    param($FilePath, $WorkingDirectory, $ArgumentList, [switch]$Wait, [switch]$PassThru)
    $fixture.Action += 'modify'
    if (-not $Wait -or -not $PassThru -or
        $ArgumentList -ne "modify --installPath `"$instancePath`" --quiet --norestart$($fixture.Additions)") { throw 'Bad modify options.' }
    [pscustomobject]@{ ExitCode = $fixture.Code }
}
function Test-Case($Initial, $Expected, $Action = '', $Final = '[]', $Code = 0, $Probe = 0, [switch]$Inspect, $Plan = $bundle) {
    $fixture = @{ Initial = $Initial; Final = $Final; Code = $Code; Probe = $Probe; Action = ''; Reads = 0 }
    $fixture.Range = if ($Plan.version -eq '17.0') { '[17.0,18.0)' } else { '[18.0,19.0)' }
    if ($Plan.components.Count) { $fixture.Additions = ' --add ' + ($Plan.components -join ' --add ') }
    $failure = $null
    try { $result = @(& $subject -PackageId 'Test.Community' -Plan $Plan -Inspect:$Inspect) } catch { $failure = $_.Exception.Message }
    if ($failure) {
        if ($Expected -in 'Present', 'Installed', 'Pending', 'Absent' -or $failure -notlike "*$Expected*") { throw $failure }
    } elseif ($Expected -eq 'Absent') {
        if ($result.Count) { throw "Expected no result. Got $result." }
    } elseif ($result.Count -ne 1 -or $result[0].State -ne $Expected -or -not $result[0].Detail) {
        throw "Expected one $Expected result. Got $result."
    }
    if ($Inspect -and $fixture.Reads -ne 1) { throw 'Inspection should take one snapshot.' }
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
if ($args -notcontains $fixture.Range -or $args -notcontains 'Microsoft.VisualStudio.Product.Community') {
    throw 'Unexpected product or version filter.'
}
if ($fixture.Reads -eq 1) { $fixture.Initial } else { $fixture.Final }
exit $fixture.Probe
'@
    $ready = New-Instance
    $partial = New-Instance -Packages $ids[0..7]
    Test-Case '[]' 'Absent' -Inspect
    Test-Case $ready 'Present' -Plan $bare -Inspect
    Test-Case '[]' 'Installed' 'install' (New-Instance -Packages @()) -Plan $bare

    foreach ($bad in 'Bad --all', '--includeOptional', "Bad`n", '') {
        Test-Case '[]' 'Invalid Visual Studio component ID' -Plan (New-Plan @($bad))
    }
    Test-Case '[]' 'Invalid Visual Studio plan' -Plan (New-Plan -Version '18.0 --all')
    Test-Case '[]' 'Invalid MSVC plan' -Plan (New-Plan $ids[3..4] @{ MSVC = '14.50.*' })
    Test-Case '[]' 'Invalid MSVC plan' -Plan (New-Plan @($ids[3]) @{ MSVC = '14.50.35723' })
    Test-Case '[]' 'Invalid MSVC plan' -Plan (New-Plan $ids[3..4] @{ MSVC = '14.51.36000' })
    Test-Case '[]' 'Invalid Windows SDK plan' -Plan (New-Plan @($ids[5]) @{ WindowsSDK = '..\bad' })
    Test-Case '[]' 'Invalid Windows SDK plan' -Plan (New-Plan @($ids[5]) @{ WindowsSDK = '10.0.28000.0' })

    # A newer toolset alongside the selected family cannot satisfy it.
    $tools = Join-Path $instancePath 'VC\Tools\MSVC'
    $cl = Join-Path $tools '14.50.35717\bin\Hostx64\x64\cl.exe'
    $other = Join-Path $tools '14.51.36000\bin\Hostx64\x64\cl.exe'
    New-Item -ItemType File -Path $other -Value '14.51.36000' -Force | Out-Null
    New-Item -ItemType Directory -Path (Split-Path -Parent $cl) -Force | Out-Null
    Test-Case $ready 'cl.exe 14.50.35723' -Inspect
    New-Item -ItemType File -Path $cl -Value '14.50.35722' -Force | Out-Null
    Test-Case $ready 'cl.exe 14.50.35723' -Inspect
    Test-Case '[]' 'cl.exe 14.50.35723' 'install' $ready
    Set-Content -LiteralPath $cl -Value '14.51.36000'
    Test-Case $ready 'cl.exe 14.50.35723' -Inspect

    # Servicing updates the product version in place. Only the selected SDK counts.
    Set-Content -LiteralPath $cl -Value '14.50.35740'
    Test-Case $ready 'Present' -Plan $compiler -Inspect
    Test-Case '[]' 'Installed' 'install' (New-Instance -Packages $ids[3..4]) -Plan $compiler
    Test-Case (New-Instance -Packages @($ids[3])) 'Installed' 'modify' $ready -Plan $compiler
    foreach ($header in 'um\Windows.h', 'ucrt\corecrt.h') {
        New-Item -ItemType File -Path (Join-Path $kitsRoot "Include\10.0.28000.0\$header") -Force | Out-Null
        Test-Case $ready "10.0.26100.0 is missing $header" -Inspect
        New-Item -ItemType File -Path (Join-Path $kitsRoot "Include\10.0.26100.0\$header") -Force | Out-Null
    }
    Test-Case $ready 'Present' -Inspect

    # The native KitsRoot10 can point at Program Files while the SDK lives in Program Files (x86).
    $kitsKey = 'SOFTWARE\Microsoft\Windows Kits\Installed Roots\KitsRoot10'
    $registry["Registry64\$kitsKey"] = Join-Path $temp 'Program Files\Windows Kits\10'
    Test-Case $ready 'Present' -Inspect

    # Neither a different SDK version nor two partial installations satisfy the plan.
    $otherRoot = Join-Path $temp 'Custom SDK'
    $registry["Registry32\$kitsKey"] = $otherRoot
    $ucrt = 'Include\10.0.26100.0\ucrt\corecrt.h'
    New-Item -ItemType File -Path (Join-Path $otherRoot $ucrt) -Force | Out-Null
    Remove-Item -LiteralPath (Join-Path $kitsRoot $ucrt)
    Test-Case $ready 'Custom SDK*missing um\Windows.h.*Windows Kits*missing ucrt\corecrt.h.' -Inspect
    New-Item -ItemType File -Path (Join-Path $otherRoot 'Include\10.0.26100.0\um\Windows.h') -Force | Out-Null
    Test-Case $ready 'Present' -Inspect
    $registry.Clear()
    $registry['Registry64\SOFTWARE\Microsoft\Microsoft SDKs\Windows\v10.0\InstallationFolder'] = $otherRoot
    Test-Case $ready 'Present' -Inspect
    $registry.Clear()
    New-Item -ItemType File -Path (Join-Path $kitsRoot $ucrt) -Force | Out-Null

    # Exercise the real read-only registry calls on Windows with a known good fallback.
    if ($env:OS -eq 'Windows_NT') { Remove-Item Alias:Get-SdkRegistryValue }
    Test-Case $partial 'Absent' -Inspect
    Set-Content -LiteralPath $cl -Value '14.50.35722'
    Test-Case $ready 'Present' -Plan $windows -Inspect
    Test-Case '[]' 'Installed' 'install' (New-Instance -Packages @($ids[5])) -Plan $windows
    Test-Case (New-Instance -Packages @('Microsoft.VisualStudio.Component.Windows11SDK.28000')) 'Installed' 'modify' $ready -Plan $windows
    Set-Content -LiteralPath $cl -Value '14.50.35723'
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
