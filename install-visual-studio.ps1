param(
    [ValidatePattern('\A[A-Za-z0-9][A-Za-z0-9_.-]*\z')]
    [string] $PackageId = 'Microsoft.VisualStudio.Community',
    [switch] $Inspect,
    [Parameter(Mandatory = $true)]
    $Plan
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$installer = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer'
$vswhere = Join-Path $installer 'vswhere.exe'
$setup = Join-Path $installer 'setup.exe'
$product = 'Microsoft.VisualStudio.Product.Community'

# Setup accepts a single command line. Each component must be one plain ID.
$major = ($Plan.version -as [version]).Major
$components = $Plan.components
if (!$major -or $components -isnot [array]) { throw 'Invalid Visual Studio plan.' }
foreach ($id in $components) {
    if ($id -isnot [string] -or $id -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9_.-]*\z') {
        throw 'Invalid Visual Studio component ID.'
    }
}
$range = "[$major.0,$($major + 1).0)"
$msvc = $Plan.versions.MSVC -as [version]
$sdk = $Plan.versions.WindowsSDK -as [version]
$compilers = $components -like 'Microsoft.VisualStudio.Component.VC.*.x86.x64'
if ($null -ne $Plan.versions.MSVC -or $compilers.Count) {
    if (!$msvc -or $msvc.Build -lt 0 -or $msvc.Revision -ge 0 -or $compilers.Count -ne 1 -or
        $compilers[0] -notlike "Microsoft.VisualStudio.Component.VC.$($msvc.ToString(2)).*.x86.x64" -or
        $components -notcontains ($compilers[0] -replace '\.x86\.x64\z', '.ATL')) {
        throw 'Invalid MSVC plan. Select a three-part version and matching compiler and ATL components.'
    }
    $family = $msvc.ToString(2)
}
$sdks = $components -like 'Microsoft.VisualStudio.Component.Windows11SDK.*'
if ($null -ne $Plan.versions.WindowsSDK -or $sdks.Count) {
    if (!$sdk -or $sdk.Revision -lt 0 -or $sdks.Count -ne 1 -or
        $sdks[0] -ne "Microsoft.VisualStudio.Component.Windows11SDK.$($sdk.Build)") {
        throw 'Invalid Windows SDK plan. Select a four-part version and matching SDK component.'
    }
}

function Get-SdkRegistryValue($View, $Path, $Name) {
    $machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', $View)
    $key = $null
    try {
        $key = $machine.OpenSubKey($Path)
        if ($key) { $key.GetValue($Name) }
    } finally {
        if ($key) { $key.Dispose() }
        $machine.Dispose()
    }
}

function Assert-WindowsSdk($Version) {
    # The 64-bit KitsRoot10 can point to Program Files even for an SDK in Program Files (x86).
    $roots = @(
        foreach ($view in 'Registry32', 'Registry64') {
            Get-SdkRegistryValue $view 'SOFTWARE\Microsoft\Windows Kits\Installed Roots' KitsRoot10
            Get-SdkRegistryValue $view 'SOFTWARE\Microsoft\Microsoft SDKs\Windows\v10.0' InstallationFolder
        }
        Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10'
    )
    $errors = foreach ($kits in $roots) {
        if ($kits -isnot [string] -or ![IO.Path]::IsPathRooted($kits)) { continue }
        $include = [IO.Path]::Combine($kits, 'Include', $Version.ToString())
        $missing = foreach ($header in 'um\Windows.h', 'ucrt\corecrt.h') {
            if (!(Test-Path -LiteralPath "$include\$header" -PathType Leaf)) { $header }
        }
        if (!$missing) { return }
        "$include is missing $($missing -join ' and ')."
    }
    throw "Check Windows SDK $Version in Visual Studio Installer. $(($errors | Select-Object -Unique) -join ' ')"
}

function Test-Components($Instance) {
    if (!$components.Count) { return $true }
    if ($Instance.packages -isnot [array] -or !$Instance.packages.Count) {
        throw 'vswhere.exe could not read the installed packages.'
    }
    $ids = foreach ($package in $Instance.packages) {
        if (!$package.id) { throw 'vswhere.exe returned a package without an ID.' }
        $package.id
    }

    # Visual Studio can service cl.exe without renaming its toolset directory.
    if ($msvc -and $ids -contains $compilers[0]) {
        $tools = Join-Path $Instance.installationPath 'VC\Tools\MSVC'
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
    if ($sdk -and $ids -contains $sdks[0]) {
        Assert-WindowsSdk $sdk
    }
    return -not ($components | Where-Object { $ids -notcontains $_ })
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
        $lines = & $vswhere -all -sort -products $product -version $range -format json -include packages -utf8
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
            $ready = Test-Components $item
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

$verified = "Verified Visual Studio Community $major.x."
if ($msvc) { $verified += " MSVC $family." }
if ($sdk) { $verified += " Windows SDK $sdk." }
$restart = 'Restart Windows, then rerun to verify Visual Studio.'
$before = Get-VisualStudio
if ($before -and $before.Ready) { return [pscustomobject]@{ State = 'Present'; Detail = $verified } }
if ($before -and $before.Restart) { return [pscustomobject]@{ State = 'Pending'; Detail = $restart } }

$additions = ($components | ForEach-Object { " --add $_" }) -join ''
$instanceId = ''
$state = 'Installed'
if ($before -and !(Test-Path -LiteralPath $setup -PathType Leaf)) {
    throw 'setup.exe is missing. Repair the Visual Studio Installer and rerun.'
}
if ($Inspect) { return }
if ($before) {
    $instanceId = $before.Id
    # Only the bootstrapper supports --wait. Start setup outside its own folder.
    $options = "modify --installPath `"$($before.Path)`" --quiet --norestart$additions"
    $process = Start-Process -FilePath $setup -WorkingDirectory $env:windir -ArgumentList $options -Wait -PassThru
    $code = $process.ExitCode
    if ($null -eq $code) { throw 'Visual Studio setup.exe returned no exit code.' }
    if ($code -eq 740) { throw 'setup.exe failed (740). Rerun Visual Studio setup as administrator.' }
    if ($code -in 1003, 8006) { throw "setup.exe failed ($code). Close Visual Studio and rerun." }
    if ($code -notin 0, 3010, 1641) { throw "Visual Studio setup.exe failed with exit code $code." }
    $reboot = $code -in 3010, 1641
} else {
    # WinGet returns its own codes even when the bootstrapper requests a restart.
    $options = "--quiet --wait --norestart$additions"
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
    Detail = "Exit code $code. Setup unverified. Check Visual Studio Installer, wait for it to finish and rerun."
}
