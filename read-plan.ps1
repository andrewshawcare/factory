# Reading the plan requires neither a .NET SDK nor network access.
$ErrorActionPreference = 'Stop'
$source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'dependencies.json')).Replace("`r`n", "`n")
$sha = [Security.Cryptography.SHA256]::Create()
try {
    $digest = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($source))).Replace('-', '')
} finally {
    $sha.Dispose()
}
$plan = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'dependencies.lock.json') | ConvertFrom-Json
if ($digest -ne $plan.sourceSha256) {
    throw 'Stale dependency plan. Run dotnet run --project resolve in the repository and review the changes.'
}
$vs = $plan.targets.'Microsoft.VisualStudio.Community'
$minimum = [version]$plan.targets.'Docker.DockerDesktop'.versions.WSL
$family = ([version]$vs.versions.MSVC).ToString(2)
$sdkBuild = ([version]$vs.versions.WindowsSDK).Build
if (!$minimum -or $vs.components -isnot [array] -or
    !($vs.components -like "Microsoft.VisualStudio.Component.VC.$family.*.x86.x64") -or
    !($vs.components -like "Microsoft.VisualStudio.Component.VC.$family.*.ATL") -or
    $vs.components -notcontains "Microsoft.VisualStudio.Component.Windows11SDK.$sdkBuild" -or
    ($vs.components | Where-Object { $_ -notmatch '^[A-Za-z0-9_.-]+$' })) {
    throw 'Invalid dependency plan. Regenerate dependencies.lock.json before provisioning.'
}
# Every locked dependency needs an installer that can also verify it.
foreach ($target in $plan.targets.PSObject.Properties) {
    $supported = @('WSL')
    if ($target.Value.components.Count) {
        if (($target.Value.components -join ',') -ne ($vs.components -join ',')) {
            throw "Select the complete Visual Studio toolchain for $($target.Name)."
        }
        $supported += 'Unreal.Toolchain', 'MSVC', 'WindowsSDK'
    }
    foreach ($id in $target.Value.versions.PSObject.Properties.Name) {
        if ($id -notin $supported) { throw "No installer for $id on $($target.Name)." }
    }
}
$plan.targets
