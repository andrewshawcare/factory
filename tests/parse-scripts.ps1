# Parses each PowerShell script of the repository, and fails when a script has
# a syntax error. The check runs no script.
#
# The workflow runs this check twice: with PowerShell 7 and with Windows
# PowerShell 5.1. A new Windows 11 has only Windows PowerShell 5.1, which
# refuses some syntax that PowerShell 7 accepts. So this check itself uses
# only what both versions accept.

$repository = Split-Path -Parent $PSScriptRoot
$failed = $false

Get-ChildItem -Path $repository -Filter *.ps1 -Recurse |
ForEach-Object {
    $tokens = $null
    $errors = $null

    [System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref] $tokens, [ref] $errors) | Out-Null

    foreach ($parseError in $errors) {
        Write-Host "$($_.Name):$($parseError.Extent.StartLineNumber): $($parseError.Message)"
        $failed = $true
    }
}

if ($failed) {
    exit 1
}

Write-Host "Each script parses."
