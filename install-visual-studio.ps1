$packageId = "Microsoft.VisualStudio.Community"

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
#   Games Launcher, which has a script of its own.
# - Microsoft.VisualStudio.Component.VC.ASAN is the AddressSanitizer of the
#   latest toolset. The 14.50 toolset holds an AddressSanitizer of its own.
# - Microsoft.VisualStudio.Workload.NetCrossPlat is on Epic's page only. The
#   file of the engine does not name it.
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

# winget passes this text to the Visual Studio installer in place of its own
# options. So the text names the quiet mode itself.
$installerOptions = "--quiet --wait --norestart"

foreach ($component in $components) {
    $installerOptions += " --add $component"
}

winget list --exact --id $packageId

if ($?) {
    Write-Host "${packageId} is already installed."
} else {
    winget install --exact --id $packageId --override $installerOptions
}
