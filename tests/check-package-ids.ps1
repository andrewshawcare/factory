# Checks that the winget community repository, microsoft/winget-pkgs, still
# holds each package id that an install script names. The id
# Nvidia.GeForceExperience left that repository in 2025, and the script that
# named it then installed nothing.
#
# The folder of a package is manifests/<first letter>/<the parts of the id>.
# The check asks GitHub for that folder with the program gh, which reads its
# token from the variable GH_TOKEN.

$repository = Split-Path -Parent $PSScriptRoot
$failed = $false

Get-ChildItem -Path $repository -Filter "install-*.ps1" |
ForEach-Object {
    $match = Select-String -Path $_.FullName -Pattern '^\$packageId = "([^"]+)"' | Select-Object -First 1

    if (-not $match) {
        Write-Host "$($_.Name): no package id, skipped."
        return
    }

    $packageId = $match.Matches[0].Groups[1].Value
    $firstLetter = $packageId.Substring(0, 1).ToLowerInvariant()
    $folder = "manifests/$firstLetter/" + ($packageId -replace '\.', '/')

    gh api "repos/microsoft/winget-pkgs/contents/$folder" --silent 2>$null

    if ($LASTEXITCODE -eq 0) {
        Write-Host "$($_.Name): $packageId exists."
    } else {
        Write-Host "$($_.Name): $packageId is not in microsoft/winget-pkgs ($folder)."
        $failed = $true
    }
}

if ($failed) {
    exit 1
}
