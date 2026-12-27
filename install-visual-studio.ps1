$packageId = "Microsoft.VisualStudio.Community"

# Unreal Engine 5.9 compiles with the MSVC 14.50 toolset and refuses 14.51.
# So the list names the 14.50 toolset. The list follows Epic's page
# "Setting Up Visual Studio" for 5.9 and the file
# Engine/Config/Windows/Windows_SDK.json of the engine.
$components = @(
    "Microsoft.VisualStudio.Workload.NativeDesktop",
    "Microsoft.VisualStudio.Workload.NativeGame",
    "Microsoft.VisualStudio.Workload.ManagedDesktop",
    "Microsoft.VisualStudio.Component.VC.14.50.18.0.x86.x64",
    "Microsoft.VisualStudio.Component.VC.14.50.18.0.ATL",
    "Microsoft.VisualStudio.Component.Windows11SDK.26100",
    "Microsoft.VisualStudio.Component.VC.DiagnosticTools",
    "Microsoft.VisualStudio.Component.VC.ASAN",
    "Microsoft.Net.Component.4.8.TargetingPack",
    "Component.Unreal.Ide",
    "Component.Unreal.Debugger"
)

# winget passes this text to the Visual Studio installer in place of its own
# options. So the text names the quiet mode itself.
$installerOptions = "--quiet --wait --norestart --includeRecommended"

foreach ($component in $components) {
    $installerOptions += " --add $component"
}

winget list --exact --id $packageId

if ($?) {
    Write-Host "${packageId} is already installed."
} else {
    winget install --exact --id $packageId --override $installerOptions
}
