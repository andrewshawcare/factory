$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$minimum = [version]'2.1.5' # Docker Desktop's WSL 2 backend
$state = 'Present'
$restart = [pscustomobject]@{ State = 'Pending'; Detail = 'Restart Windows and rerun Factory to verify WSL 2.' }

function Get-WslVersion {
    $lines = @(wsl.exe --version)
    if ($LASTEXITCODE -ne 0) { throw "wsl.exe --version exited with code $LASTEXITCODE." }

    # WSL writes UTF-16 by default. Only the first line describes the package.
    if (!$lines.Count -or ($lines[0] -replace '\x00', '') -notmatch '[0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?') {
        throw 'Cannot read the WSL package version from wsl.exe --version.'
    }
    [version]$Matches[0]
}

function Get-WslService {
    Get-CimInstance -ClassName Win32_Service -Filter "Name='WslService'"
}

$platform = Get-CimInstance -ClassName Win32_OptionalFeature -Filter "Name='VirtualMachinePlatform'"
if (!$platform -or $platform.InstallState -notin 1, 2, 3) {
    throw 'Cannot determine the state of Virtual Machine Platform.'
}

# Avoid invoking the Windows bootstrap prompt as a version probe.
$service = Get-WslService
if (!$service -or $platform.InstallState -ne 1) {
    wsl.exe --install --no-distribution | Out-Host
    if ($LASTEXITCODE -notin 0, 3010) {
        throw "wsl.exe --install --no-distribution exited with code $LASTEXITCODE. Check administrator access."
    }
    # Enabling Virtual Machine Platform requires a restart even when WSL returns zero.
    if ($platform.InstallState -ne 1 -or $LASTEXITCODE -eq 3010) { return $restart }
    $service = Get-WslService
    if (!$service) { throw 'wsl.exe --install returned 0 but WslService is missing.' }
    $state = 'Installed'
}

if ($service.StartMode -eq 'Disabled') { throw 'WslService is disabled. Check Windows service settings.' }
$hostSystem = Get-CimInstance -ClassName Win32_ComputerSystem
if (!$hostSystem -or $null -eq $hostSystem.HypervisorPresent) { throw 'Cannot verify the Windows hypervisor.' }
if (!$hostSystem.HypervisorPresent) {
    return [pscustomobject]@{ State = 'Pending'; Detail = 'Check firmware virtualization and hypervisor startup, restart Windows and rerun Factory.' }
}

$version = Get-WslVersion
if ($version -lt $minimum) {
    wsl.exe --update | Out-Host
    if ($LASTEXITCODE -eq 3010) { return $restart }
    if ($LASTEXITCODE -ne 0) { throw "wsl.exe --update exited with code $LASTEXITCODE." }
    $version = Get-WslVersion
    if ($version -lt $minimum) { throw "wsl.exe --update returned 0 but WSL $version is below $minimum." }
    $state = 'Installed'
}

[pscustomobject]@{ State = $state; Detail = "WSL $version with Virtual Machine Platform enabled." }
