# Checks that the winget community repository, microsoft/winget-pkgs, still
# holds each package id that an install script names. The id
# Nvidia.GeForceExperience left that repository in 2025, and the script that
# named it then installed nothing.
#
# The folder of a package is manifests/<first letter>/<the parts of the id>,
# with the first letter in lower case. Each version of the package has a
# folder of its own there, and that folder holds the file
# <id>.installer.yaml. A folder can exist for an id that is no package:
# manifests/p/Python/Python holds only the folders of other packages. So an id
# passes only when a version folder holds that file.
#
# The check sends GitHub one request for each id with the program gh, which
# reads its token from the variable GH_TOKEN. The request lists the folder of
# the id and the names in each folder below it.

# These scripts install without winget. Each other install script must have a
# line of the form $packageId = "Publisher.Package".
$scriptsWithoutPackageId = @("install-wsl.ps1")

$query = 'query($owner: String!, $name: String!, $path: String!) { repository(owner: $owner, name: $name) { object(expression: $path) { ... on Tree { entries { name object { ... on Tree { entries { name } } } } } } } }'

$repository = Split-Path -Parent $PSScriptRoot
$failed = $false

Get-ChildItem -Path $repository -Filter "install-*.ps1" |
ForEach-Object {
    $scriptName = $_.Name
    $match = Select-String -Path $_.FullName -Pattern '^\$packageId = "([^"]+)"' | Select-Object -First 1

    if (-not $match) {
        if ($scriptsWithoutPackageId -contains $scriptName) {
            Write-Host "${scriptName}: no package id, skipped."
        } else {
            Write-Host ($scriptName + ': no line of the form $packageId = "Publisher.Package".')
            $failed = $true
        }

        return
    }

    $packageId = $match.Matches[0].Groups[1].Value
    $firstLetter = $packageId.Substring(0, 1).ToLowerInvariant()
    $folder = "manifests/$firstLetter/" + ($packageId -replace '\.', '/')
    $installerFile = $packageId + ".installer.yaml"

    $answer = gh api graphql -f "query=$query" -f "owner=microsoft" -f "name=winget-pkgs" -f "path=HEAD:$folder" 2>$null

    # gh ends with an error when GitHub does not answer the request, for
    # example without a token or during an outage. Such an error says nothing
    # about the id.
    if ($LASTEXITCODE -ne 0) {
        Write-Host "${scriptName}: the request to GitHub for $packageId failed (gh exit code $LASTEXITCODE). The id was not checked."
        $failed = $true
        return
    }

    # For a folder that does not exist, the answer holds no object.
    $tree = ($answer | Out-String | ConvertFrom-Json).data.repository.object

    if (-not $tree) {
        Write-Host "${scriptName}: $packageId is not in microsoft/winget-pkgs ($folder)."
        $failed = $true
        return
    }

    $versions = @($tree.entries | Where-Object { $_.object.entries.name -contains $installerFile })

    if ($versions.Count -eq 0) {
        Write-Host "${scriptName}: $packageId is no package in microsoft/winget-pkgs. No version folder in $folder holds $installerFile."
        $failed = $true
        return
    }

    Write-Host "${scriptName}: $packageId exists."
}

if ($failed) {
    exit 1
}
