[CmdletBinding(DefaultParameterSetName = 'Profiles', PositionalBinding = $false)]
param(
    [Parameter(ParameterSetName = 'Profiles')]
    [ValidateNotNullOrEmpty()]
    [string[]] $Profile,

    [Parameter(ParameterSetName = 'Items')]
    [ValidateNotNullOrEmpty()]
    [string[]] $Only,

    [Parameter(ParameterSetName = 'List')]
    [switch] $List
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$catalog = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'packages.psd1')
$ids = @($catalog.Keys | Sort-Object)
$profiles = @($catalog.Values | ForEach-Object { $_ } | Sort-Object -Unique)
if (!$ids.Count -or !$profiles.Count) { throw 'The package catalog is empty.' }

if ($List) {
    foreach ($name in $profiles) {
        $members = $ids | Where-Object { $catalog[$_] -contains $name }
        Write-Output ("{0}: {1}" -f $name, ($members -join ', '))
    }
    Write-Output 'WSL is included with Docker Desktop and can be selected with -Only WSL.'
    exit 0
}

# Validate the entire request before running anything. Select from the catalog
# so IDs keep their exact spelling and overlapping profiles install each app once.
foreach ($name in $Profile) {
    if ($name -notin $profiles) { throw "Unknown profile '$name'. Use -List to see profiles." }
}
foreach ($name in $Only) {
    if ($name -ne 'WSL' -and $name -notin $ids) { throw "Unknown item '$name'. Use -List to see IDs." }
}

$selected = @(foreach ($id in $ids) {
    if ($Only) {
        if ($id -in $Only) { $id }
    } elseif (!$Profile -or ($catalog[$id] | Where-Object { $_ -in $Profile })) {
        $id
    }
})

if ($selected.Count -and !(Get-Command winget.exe -ErrorAction SilentlyContinue)) {
    throw 'WinGet is unavailable. Check App Installer registration and reopen PowerShell.'
}
if ('WSL' -in $Only -or 'Docker.DockerDesktop' -in $selected) {
    & (Join-Path $PSScriptRoot 'install-wsl.ps1')
}

foreach ($id in $selected) {
    if ($id -eq 'Microsoft.VisualStudio.Community') {
        & (Join-Path $PSScriptRoot 'install-visual-studio.ps1') -PackageId $id
        continue
    }

    winget.exe install --source winget --id $id --exact --silent --no-upgrade
    $code = $LASTEXITCODE
    # APPINSTALLER_CLI_ERROR_PACKAGE_ALREADY_INSTALLED is expected with --no-upgrade.
    if ($code -eq -1978335135) { Write-Host "$id is already installed." }
    elseif ($code -ne 0) { throw "WinGet failed for $id with exit code $code." }
}
exit 0
