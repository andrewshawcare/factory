param([switch] $Inspect)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$bin = $env:CODEX_INSTALL_DIR
if (!$bin) { $bin = Join-Path $env:LOCALAPPDATA 'Programs\OpenAI\Codex\bin' }
$launcher = Join-Path $bin 'codex.exe'

# A WinGet registration or a temporary PowerShell alias cannot verify the standalone CLI.
function Test-StandaloneCodex {
    if (!(Test-Path -LiteralPath $launcher -PathType Leaf)) { return $false }
    $userPath = Get-ItemPropertyValue -LiteralPath 'HKCU:\Environment' -Name Path -ErrorAction SilentlyContinue
    if (($userPath -split ';') -notcontains $bin) { return $false }
    $version = & $launcher --version
    return $LASTEXITCODE -eq 0 -and $version -match '\d+\.\d+\.\d+'
}

$legacy = '--source', 'winget', '--id', 'OpenAI.Codex', '--exact', '--disable-interactivity'
winget.exe list @legacy | Out-Null
$remove = $LASTEXITCODE -eq 0
if (!$remove -and $LASTEXITCODE -ne -1978335212) { # 0x8A150014 means no matching package
    throw "WinGet could not check the old Codex CLI installation (exit $LASTEXITCODE)."
}

$ready = Test-StandaloneCodex
if ($ready -and !$remove) { return [pscustomobject]@{ State = 'Present'; Detail = 'Verified standalone Codex CLI.' } }
if ($Inspect) { return }

if (!$ready) {
    # Pin the installer script. Let OpenAI install and update the current CLI.
    $uri = 'https://github.com/openai/codex/releases/download/rust-v0.180.0/install.ps1'
    $sha256 = '1A0FEDBF69FF4DC63D8E34D688AFC8B7DE67C3003ED9EA9783495FC8C08835BD'
    $script = Join-Path ([IO.Path]::GetTempPath()) ("codex-" + [guid]::NewGuid() + '.ps1')
    $previous = $env:CODEX_NON_INTERACTIVE
    try {
        Invoke-WebRequest -UseBasicParsing -Uri $uri -OutFile $script
        if ((Get-FileHash -LiteralPath $script -Algorithm SHA256).Hash -ne $sha256) {
            throw 'Codex installer checksum mismatch. The installer did not run.'
        }
        $env:CODEX_NON_INTERACTIVE = '1'
        & $script -Release latest | Out-Host
    } finally {
        $env:CODEX_NON_INTERACTIVE = $previous
        Remove-Item -LiteralPath $script -Force -ErrorAction SilentlyContinue
    }
    if (!(Test-StandaloneCodex)) { throw "Check $launcher --version and the user PATH. The WinGet CLI was left alone." }
}

if ($remove) {
    winget.exe uninstall @legacy --silent | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Standalone Codex works. WinGet CLI removal failed (exit $LASTEXITCODE). Close Codex and retry." }
}
[pscustomobject]@{ State = 'Installed'; Detail = 'Verified standalone Codex CLI. Open a new terminal and run codex --version.' }
