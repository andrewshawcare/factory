param(
    [ValidateNotNullOrEmpty()]
    [string] $PackageId = 'Microsoft.VisualStudio.Community'
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$installer = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer'
$vswhere = Join-Path $installer 'vswhere.exe'
$setup = Join-Path $installer 'setup.exe'
$product = 'Microsoft.VisualStudio.Product.Community'

# UE 5.9 prefers MSVC 14.50. See Engine/Config/Windows/Windows_SDK.json
# and Epic's "Setting Up Visual Studio". Keep the versioned tools and ATL.
# In the VS 18.13.2 catalog, recommended components pull in the latest
# toolset (14.52), as do Component.Unreal.Ide, Component.Unreal.Debugger,
# Microsoft.VisualStudio.Component.VC.DiagnosticTools and Component.Unreal.
# Factory installs the Epic launcher separately. MSVC 14.50 has its own
# AddressSanitizer. NetCrossPlat is absent from the engine's list, and
# Community already requires CoreEditor.
$components = @(
    'Microsoft.VisualStudio.Workload.NativeDesktop'
    'Microsoft.VisualStudio.Workload.NativeGame'
    'Microsoft.VisualStudio.Workload.ManagedDesktop'
    'Microsoft.VisualStudio.Component.VC.14.50.18.0.x86.x64'
    'Microsoft.VisualStudio.Component.VC.14.50.18.0.ATL'
    'Microsoft.VisualStudio.Component.Windows11SDK.26100'
    'Microsoft.VisualStudio.Component.VC.Llvm.Clang'
    'Microsoft.Component.CodeAnalysis.SDK'
    'Microsoft.Net.Component.4.8.TargetingPack'
)

function Get-VisualStudio([string] $InstanceId) {
    if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) {
        if (Test-Path -LiteralPath $installer) {
            throw 'vswhere.exe is missing. Repair the Visual Studio Installer and rerun.'
        }
        return
    }

    # One snapshot ties each package list to its own instance and health.
    # Read UTF-8 paths correctly even under Windows PowerShell 5.1.
    $encoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
        $lines = & $vswhere -all -sort -products $product -version '[18.0,19.0)' -format json -include packages -utf8
        $code = $LASTEXITCODE
    } finally {
        [Console]::OutputEncoding = $encoding
    }
    if ($code -ne 0) { throw "vswhere.exe failed with exit code $code." }
    $json = $lines -join "`n"
    if ($json -match '^\s*\[\s*\]\s*$') { return }
    if ($json -notmatch '^\s*\[\s*\{') { throw 'vswhere.exe returned an invalid instance list.' }

    # Prefer an instance with every component. Otherwise modify the newest
    # one. After a modification, verify exactly the instance we touched.
    $newest = $null
    foreach ($item in (ConvertFrom-Json -InputObject $json)) {
        if ([string]::IsNullOrWhiteSpace($item.instanceId)) { throw 'vswhere.exe returned an instance without an ID.' }
        if ($InstanceId -and $item.instanceId -ne $InstanceId) { continue }
        if ($item.isRebootRequired -isnot [bool]) { throw 'vswhere.exe could not determine the restart state.' }

        $ready = $false
        if (-not $item.isRebootRequired) {
            if ($item.isComplete -isnot [bool] -or -not $item.isComplete -or
                $item.isLaunchable -isnot [bool] -or -not $item.isLaunchable -or
                [string]::IsNullOrWhiteSpace($item.installationPath)) {
                throw 'Check the incomplete installation in Visual Studio Installer. Finish or repair it and rerun.'
            }
            if ($item.packages -isnot [array] -or -not $item.packages.Count) {
                throw 'vswhere.exe could not read the installed packages.'
            }
            $ids = foreach ($package in $item.packages) {
                if (-not $package.id) { throw 'vswhere.exe returned a package without an ID.' }
                $package.id
            }
            $ready = -not ($components | Where-Object { $ids -notcontains $_ })
        }

        $candidate = [pscustomobject]@{
            Id = $item.instanceId
            Path = $item.installationPath
            Restart = $item.isRebootRequired
            Ready = $ready
        }
        if ($ready) { return $candidate }
        if (-not $newest) { $newest = $candidate }
    }
    return $newest
}

$verified = 'Verified all required Visual Studio 2026 Community components.'
$restart = 'Restart Windows, then rerun to verify Visual Studio.'
$before = Get-VisualStudio
if ($before -and $before.Ready) { return [pscustomobject]@{ State = 'Present'; Detail = $verified } }
if ($before -and $before.Restart) { return [pscustomobject]@{ State = 'Pending'; Detail = $restart } }

$additions = '--add ' + ($components -join ' --add ')
$instanceId = ''
$state = 'Installed'
if ($before) {
    $instanceId = $before.Id
    if (-not (Test-Path -LiteralPath $setup -PathType Leaf)) {
        throw 'setup.exe is missing. Repair the Visual Studio Installer and rerun.'
    }
    # Only the bootstrapper supports --wait. Start setup outside its own folder.
    $options = "modify --installPath `"$($before.Path)`" --quiet --norestart $additions"
    $process = Start-Process -FilePath $setup -WorkingDirectory $env:windir -ArgumentList $options -Wait -PassThru
    $code = $process.ExitCode
    if ($null -eq $code) { throw 'Visual Studio setup.exe returned no exit code.' }
    if ($code -eq 740) { throw 'setup.exe failed (740). Rerun Visual Studio setup as administrator.' }
    if ($code -in 1003, 8006) { throw "setup.exe failed ($code). Close Visual Studio and rerun." }
    if ($code -notin 0, 3010, 1641) { throw "Visual Studio setup.exe failed with exit code $code." }
    $reboot = $code -in 3010, 1641
} else {
    # WinGet returns its own codes even when the bootstrapper requests a restart.
    $options = "--quiet --wait --norestart $additions"
    winget.exe install --source winget --id $PackageId --exact --no-upgrade --override $options | Out-Host
    $code = $LASTEXITCODE
    if ($code -eq -1978335135) { $state = 'Present' } # WinGet already sees the product
    $reboot = $code -in -1978334967, -1978334966, -1978334965
    if ($code -ne 0 -and $state -ne 'Present' -and -not $reboot) {
        throw "WinGet failed for $PackageId with exit code $code."
    }
}

$after = Get-VisualStudio -InstanceId $instanceId
if ($reboot -or ($after -and $after.Restart)) {
    if ($code -in 1641, -1978334965) { $restart = 'A restart was initiated. Rerun after Windows starts.' }
    return [pscustomobject]@{ State = 'Pending'; Detail = "Exit code $code. $restart" }
}
if ($after -and $after.Ready) { return [pscustomobject]@{ State = $state; Detail = $verified } }

[pscustomobject]@{
    State = 'Pending'
    Detail = "Exit code $code. Components unverified. Check Visual Studio Installer, wait for it to finish and rerun."
}
