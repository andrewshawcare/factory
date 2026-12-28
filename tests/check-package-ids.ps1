# A publisher folder such as Python.Python can exist without a package.
# Look for an installer manifest inside a version folder for each ID.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$root = Split-Path -Parent $PSScriptRoot
$catalog = Get-Content -Raw -LiteralPath (Join-Path $root 'catalog.json') | ConvertFrom-Json
$packageIds = foreach ($entry in $catalog.packages.PSObject.Properties) {
    $item = $entry.Value
    if (!$item.via -and (!$item.installer -or $item.installer -in 'winget', 'visualStudio')) { $entry.Name }
}
$query = 'query($owner: String!, $name: String!, $path: String!) { repository(owner: $owner, name: $name) { object(expression: $path) { ... on Tree { entries { name object { ... on Tree { entries { name } } } } } } } }'

$failed = $false
foreach ($packageId in $packageIds) {
    $firstLetter = $packageId.Substring(0, 1).ToLowerInvariant()
    $folder = "manifests/$firstLetter/" + ($packageId -replace '\.', '/')
    $installerFile = $packageId + ".installer.yaml"

    $answer = gh api graphql -f "query=$query" -f "owner=microsoft" -f "name=winget-pkgs" -f "path=HEAD:$folder" 2>$null

    # gh ends with an error when GitHub does not answer the request, for
    # example without a token or during an outage. Such an error says nothing
    # about the id.
    if ($LASTEXITCODE -ne 0) {
        Write-Host "The request to GitHub for $packageId failed (gh exit code $LASTEXITCODE). The id was not checked."
        $failed = $true
        continue
    }

    # For a folder that does not exist, the answer holds no object.
    $tree = ($answer | Out-String | ConvertFrom-Json).data.repository.object

    if (-not $tree) {
        Write-Host "$packageId is not in microsoft/winget-pkgs ($folder)."
        $failed = $true
        continue
    }

    $versions = @($tree.entries | Where-Object { $_.object.entries.name -contains $installerFile })

    if ($versions.Count -eq 0) {
        Write-Host "$packageId has no installer manifest in microsoft/winget-pkgs. No version folder in $folder holds $installerFile."
        $failed = $true
        continue
    }

    Write-Host "$packageId exists."
}

if ($failed) {
    exit 1
}

exit 0
