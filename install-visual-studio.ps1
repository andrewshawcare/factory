param(
    [ValidateNotNullOrEmpty()]
    [string] $PackageId = 'Microsoft.VisualStudio.Community',
    [switch] $Inspect,
    $Plan = (& (Join-Path $PSScriptRoot 'read-plan.ps1')).'Microsoft.VisualStudio.Community'
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$installer = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer'
$vswhere = Join-Path $installer 'vswhere.exe'
$setup = Join-Path $installer 'setup.exe'
$product = 'Microsoft.VisualStudio.Product.Community'

$components = $Plan.components
$msvc = [version]$Plan.versions.MSVC
$family = $msvc.ToString(2)
$sdk = $Plan.versions.WindowsSDK

function Assert-Toolchain($Instance, $Ids) {
    # Visual Studio can service cl.exe without renaming its toolset directory.
    if ($Ids -like "Microsoft.VisualStudio.Component.VC.$family.*.x86.x64") {
        $tools = Join-Path $Instance 'VC\Tools\MSVC'
        $valid = $false
        foreach ($dir in Get-ChildItem -LiteralPath $tools -Directory -Filter "$family.*") {
            $cl = Get-Item -LiteralPath (Join-Path $dir.FullName 'bin\Hostx64\x64\cl.exe') -ErrorAction SilentlyContinue
            if (!$cl) { continue }
            $info = $cl.VersionInfo
            $version = [version]::new($info.ProductMajorPart, $info.ProductMinorPart, $info.ProductBuildPart)
            if ($version.ToString(2) -eq $family -and $version -ge $msvc) { $valid = $true; break }
        }
        if (!$valid) { throw "Update or repair MSVC $family in Visual Studio Installer. Need cl.exe $msvc or newer in that family." }
    }
    if ($Ids -contains "Microsoft.VisualStudio.Component.Windows11SDK.$(([version]$sdk).Build)") {
        $kits = Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots' -Name KitsRoot10
        foreach ($header in 'um\windows.h', 'ucrt\corecrt.h') {
            if (!(Test-Path -LiteralPath (Join-Path $kits "Include\$sdk\$header") -PathType Leaf)) {
                throw "Repair Windows SDK $sdk. Missing $header."
            }
        }
    }
}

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
            Assert-Toolchain $item.installationPath $ids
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

$verified = "Verified Visual Studio components, MSVC $family and SDK $sdk."
$restart = 'Restart Windows, then rerun to verify Visual Studio.'
$before = Get-VisualStudio
if ($before -and $before.Ready) { return [pscustomobject]@{ State = 'Present'; Detail = $verified } }
if ($before -and $before.Restart) { return [pscustomobject]@{ State = 'Pending'; Detail = $restart } }

$additions = '--add ' + ($components -join ' --add ')
$instanceId = ''
$state = 'Installed'
if ($before -and !(Test-Path -LiteralPath $setup -PathType Leaf)) {
    throw 'setup.exe is missing. Repair the Visual Studio Installer and rerun.'
}
if ($Inspect) { return }
if ($before) {
    $instanceId = $before.Id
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
