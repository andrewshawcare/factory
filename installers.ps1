# The provisioning loop deals only with steps and results. Keep installer
# commands and their preflight checks together here.
function Assert-Installers($Steps) {
    $usesWinGet = $Steps | Where-Object { $_.Installer -ne 'wsl' }
    if ($usesWinGet -and !(Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        throw 'WinGet is unavailable. Check App Installer registration and reopen PowerShell.'
    }
}

function Invoke-Installer($Step, [switch] $Inspect) {
    switch ($Step.Installer) {
        'codex' {
            return & (Join-Path $PSScriptRoot 'install-codex.ps1') -Inspect:$Inspect
        }
        'wsl' {
            return & (Join-Path $PSScriptRoot 'install-wsl.ps1') -Minimum $Step.Version -Inspect:$Inspect
        }
        'visualStudio' {
            return & (Join-Path $PSScriptRoot 'install-visual-studio.ps1') -PackageId $Step.Id -Plan $Step -Inspect:$Inspect
        }
        default {
            if ($Step.Installer -and $Step.Installer -ne 'winget') { throw "Unknown installer for $($Step.Id)." }
            if (!$Inspect) { Install-App $Step.Id }
        }
    }
}

function Get-InstallAction($Step) {
    switch ($Step.Installer) {
        'codex' { 'Verify or install standalone Codex CLI, then remove the old WinGet CLI if present' }
        'wsl' { "Check or enable WSL 2 ($($Step.Version) or later) without a Linux distribution" }
        'visualStudio' {
            $tools = foreach ($key in ($Step.Versions.Keys | Sort-Object)) { "$key $($Step.Versions[$key])" }
            if ($tools) { 'Check or add ' + ($tools -join ', ') }
            else { "Check or install the core IDE ($($Step.Version) family)" }
        }
        default {
            if ($Step.Note) { "Install if missing ($($Step.Note))" } else { 'Install if missing' }
        }
    }
}

function Install-App($Id) {
    winget.exe install --source winget --id $Id --exact --silent --no-upgrade | Out-Host
    $code = $LASTEXITCODE
    # WinGet uses 0x8A150061 for --no-upgrade skips, distinct from installer conflicts.
    if ($code -eq 0) { return [pscustomobject]@{ State = 'Installed'; Detail = '' } }
    if ($code -eq -1978335135) { return [pscustomobject]@{ State = 'Present'; Detail = '' } }
    if ($code -in -1978334967, -1978334966, -1978334965) {
        return [pscustomobject]@{ State = 'Pending'; Detail = "WinGet $code. Rerun after restarting Windows." }
    }
    throw "WinGet exited with code $code."
}
