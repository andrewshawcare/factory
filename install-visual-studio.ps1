param(
    [string] $PackageId = 'Microsoft.VisualStudio.Community'
)
$productId = "Microsoft.VisualStudio.Product.Community"

# Unreal Engine 5.9 prefers the MSVC 14.50 toolset and refuses 14.51. So the
# list names the 14.50 toolset, and the script does not ask for the
# recommended components of a workload, because they include the latest
# toolset.
#
# The list follows two sources: the file
# Engine/Config/Windows/Windows_SDK.json of the engine, and Epic's page
# "Setting Up Visual Studio" for 5.9. It leaves out these parts of them. The
# facts about Visual Studio 18.13.2 are from its catalog, the file
# VisualStudio.vsman that https://aka.ms/vs/18/stable/channel names.
#
# - Microsoft.VisualStudio.Component.VC.Tools.x86.x64 is the latest toolset.
#   In Visual Studio 18.13.2 that is MSVC 14.52.
# - Component.Unreal.Ide, Component.Unreal.Debugger,
#   Microsoft.VisualStudio.Component.VC.DiagnosticTools (C++ profiling tools)
#   and Component.Unreal (Unreal Engine installer) each depend on the latest
#   toolset in Visual Studio 18.13.2. Component.Unreal installs the Epic
#   Games Launcher, which Factory installs separately.
# - Microsoft.VisualStudio.Component.VC.ASAN is the AddressSanitizer of the
#   latest toolset. The 14.50 toolset holds an AddressSanitizer of its own.
# - Microsoft.VisualStudio.Workload.NetCrossPlat is on Epic's page only. The
#   file of the engine does not name it.
# - Microsoft.VisualStudio.Workload.CoreEditor is also in the file of the
#   engine. The list does not need it, because the Community product requires
#   it.
$components = @(
    "Microsoft.VisualStudio.Workload.NativeDesktop",
    "Microsoft.VisualStudio.Workload.NativeGame",
    "Microsoft.VisualStudio.Workload.ManagedDesktop",
    "Microsoft.VisualStudio.Component.VC.14.50.18.0.x86.x64",
    "Microsoft.VisualStudio.Component.VC.14.50.18.0.ATL",
    "Microsoft.VisualStudio.Component.Windows11SDK.26100",
    "Microsoft.VisualStudio.Component.VC.Llvm.Clang",
    "Microsoft.Component.CodeAnalysis.SDK",
    "Microsoft.Net.Component.4.8.TargetingPack"
)

$additions = ""

foreach ($component in $components) {
    $additions += " --add $component"
}

# The Visual Studio Installer puts vswhere.exe and setup.exe in this folder.
# vswhere.exe prints the folder of each installation that it finds. Without
# the option -all, it finds only a complete installation: one that has no
# error and waits for no restart.
$installerFolder = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer"
$vswhere = "$installerFolder\vswhere.exe"
$setup = "$installerFolder\setup.exe"

# Asks vswhere.exe for a complete installation that holds each component of
# the list, and gives the folder of that installation. The function gives
# nothing when no such installation exists or when vswhere.exe is absent. The
# script asks this question before the work and again after the work.
function Find-CompleteInstallation {
    if (Test-Path $vswhere) {
        & $vswhere -latest -products $productId -version "[18.0,19.0)" -requires $components -property installationPath | Select-Object -First 1
    }
}

# Prints the state of the installation after the work. The exit code of an
# installer does not decide the message. A quiet setup.exe can update itself
# first, and its exit code is then not always the result of the work. So the
# script asks vswhere.exe again.
function Write-InstallationState {
    $completeInstallation = Find-CompleteInstallation

    if ($completeInstallation) {
        Write-Host "Visual Studio 2026 Community now holds each component of the list."
    } else {
        Write-Host "Visual Studio 2026 Community does not hold each component of the list yet. The Visual Studio Installer can still be at work, or Windows can need a restart. Wait a few minutes, restart Windows and run this script again."
    }
}

$installation = $null

if (Test-Path $vswhere) {
    $installation = & $vswhere -all -latest -products $productId -version "[18.0,19.0)" -property installationPath | Select-Object -First 1
}

$completeInstallation = Find-CompleteInstallation

if ($completeInstallation) {
    # Case 1: a complete installation holds each component of the list.
    Write-Host "Visual Studio 2026 Community is installed with each component of the list. Nothing to install."
} elseif ($installation) {
    # Case 2: Visual Studio is installed, but it lacks a component of the
    # list, or its installation is not complete. "winget install" adds
    # nothing to an installed Visual Studio. So the Visual Studio Installer
    # adds the list. setup.exe has no option --wait, so Start-Process waits
    # for it. Microsoft's page of the command-line parameters says to start
    # setup.exe from a folder other than its own. So the working folder is
    # the folder of Windows.
    Write-Host "Visual Studio 2026 Community is installed, but a component of the list is absent or the installation is not complete. The Visual Studio Installer adds the components."

    $process = Start-Process -FilePath $setup -WorkingDirectory $env:windir -ArgumentList "modify --installPath `"$installation`" --quiet --norestart$additions" -Wait -PassThru

    if (-not $process) {
        Write-Host "The Visual Studio Installer did not start."
    } elseif ($process.ExitCode -ne 0) {
        Write-Host "The Visual Studio Installer ended with exit code $($process.ExitCode)."
    }

    Write-InstallationState
} else {
    # Case 3: Visual Studio is not installed. winget passes the text after
    # --override to the Visual Studio Installer in place of its own options.
    # So the text names the quiet mode itself.
    Write-Host "Visual Studio 2026 Community is not installed. winget installs it with the components of the list."

    winget.exe install --source winget --exact --id $PackageId --override "--quiet --wait --norestart$additions"

    # When winget did not start, no exit code exists.
    if ($null -ne $LASTEXITCODE -and $LASTEXITCODE -ne 0) {
        Write-Host "winget ended with exit code $LASTEXITCODE."
    }

    Write-InstallationState
}
