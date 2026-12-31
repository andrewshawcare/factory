# Exercise the real migration with a local installer, launcher and WinGet stand-in.
$ErrorActionPreference = 'Stop'
$originalDir = $env:CODEX_INSTALL_DIR
$originalMode = $env:CODEX_NON_INTERACTIVE
$temp = Join-Path ([IO.Path]::GetTempPath()) ("Codex " + [guid]::NewGuid())
$subject = Join-Path $temp 'install-codex.ps1'
$fixture = Join-Path $temp 'fixture.ps1'
$calls = New-Object 'System.Collections.Generic.List[string]'
$listCode = 0
$removeCode = 0
$badDownload = $false
$onPath = $true
$versionCode = 0

function winget.exe {
    $filter = '--source winget --id OpenAI.Codex --exact --disable-interactivity'
    switch ($args -join ' ') {
        "list $filter" { $calls.Add('list'); $global:LASTEXITCODE = $listCode }
        "uninstall $filter --silent" { $calls.Add('remove'); $global:LASTEXITCODE = $removeCode }
        default { throw "Unexpected WinGet call $args" }
    }
}
function Get-ItemPropertyValue($LiteralPath, $Name, $ErrorAction) {
    if ($LiteralPath -ne 'HKCU:\Environment' -or $Name -ne 'Path') { throw 'Unexpected registry query.' }
    if ($onPath) { "C:\Windows;$temp" }
}
function Invoke-WebRequest($Uri, $OutFile, [switch] $UseBasicParsing) {
    $calls.Add('download')
    Copy-Item $fixture $OutFile
    if ($badDownload) { Add-Content $OutFile '# changed' }
}
function Test-Case($Expected, $Sequence, [switch] $Inspect) {
    $calls.Clear()
    try { $result = (& $subject -Inspect:$Inspect).State } catch { $result = $_.Exception.Message }
    if ($result -notlike $Expected -or ($calls -join ',') -ne $Sequence -or $env:CODEX_NON_INTERACTIVE -ne 'before') {
        throw "Expected '$Expected' with '$Sequence'. Got '$result' with '$calls'."
    }
}

try {
    New-Item -ItemType Directory -Path $temp | Out-Null
    $env:CODEX_INSTALL_DIR = $temp
    $env:CODEX_NON_INTERACTIVE = 'before'
    Set-Content $fixture @'
param($Release)
if ($env:CODEX_NON_INTERACTIVE -ne '1' -or $Release -ne 'latest') { throw 'Unexpected installer options.' }
$calls.Add('install')
Set-Content (Join-Path $env:CODEX_INSTALL_DIR 'codex.ps1') '$calls.Add("verify"); "codex-cli 0.180.0"; exit $versionCode'
'@
    $source = Get-Content (Join-Path (Split-Path $PSScriptRoot) 'install-codex.ps1') -Raw
    $hash = (Get-FileHash $fixture).Hash
    Set-Content $subject ($source.Replace('codex.exe', 'codex.ps1') -replace '[A-F0-9]{64}', $hash)

    Test-Case '' 'list' -Inspect
    $listCode = 1
    Test-Case '*could not check*' 'list' -Inspect
    $listCode = 0
    $badDownload = $true
    Test-Case '*checksum mismatch*' 'list,download'
    $badDownload = $false
    $onPath = $false
    Test-Case '*left alone*' 'list,download,install'
    $onPath = $true
    $versionCode = 1
    Test-Case '*left alone*' 'list,verify,download,install,verify'
    $versionCode = 0
    Remove-Item (Join-Path $temp 'codex.ps1')
    $removeCode = 1
    Test-Case '*removal failed*' 'list,download,install,verify,remove'
    $removeCode = 0
    Test-Case 'Installed' 'list,verify,remove'
    $listCode = -1978335212
    Test-Case 'Present' 'list,verify' -Inspect
    Remove-Item (Join-Path $temp 'codex.ps1')
    Test-Case 'Installed' 'list,download,install,verify'
} finally {
    $env:CODEX_INSTALL_DIR = $originalDir
    $env:CODEX_NON_INTERACTIVE = $originalMode
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
