# FS25_ServerRules - release step: test the one-line installer ONLINE, exactly as players run it
# (irm raw/main/install.ps1 | iex in Windows PowerShell 5.1), but into a temporary test folder.
# Usage: powershell -File tools\test-install.ps1 -Sha256 <SHA of dist\FS25_ServerRules.zip> [-Version 0.7.0]
# Run it after the release is published and install.ps1 is pushed. Exit code 0 = ok.
param(
    [Parameter(Mandatory = $true)][string]$Sha256,
    [string]$Version = ''
)
$ErrorActionPreference = 'Stop'
$ordner = Join-Path $env:TEMP ('FS25SR-installtest-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $ordner | Out-Null
try {
    $befehl = '$env:FS25_SERVERRULES_TESTDIR = ''' + $ordner + '''; irm https://raw.githubusercontent.com/VitaCuraHUB/FS25_ServerRules/main/install.ps1 | iex'
    $ausgabe = & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command $befehl 2>&1 | Out-String
    Write-Output $ausgabe.Trim()
    $zip = Join-Path $ordner 'FS25_ServerRules.zip'
    if (-not (Test-Path $zip)) { Write-Output 'FEHLER: Installer hat keine Datei abgelegt.'; exit 1 }
    $ist = (Get-FileHash $zip -Algorithm SHA256).Hash
    if ($ist -ne $Sha256.ToUpper()) { Write-Output ('FEHLER: SHA-256 ' + $ist + ' statt ' + $Sha256); exit 1 }
    if ($Version -and $ausgabe -notmatch [regex]::Escape('v' + $Version)) { Write-Output ('FEHLER: Installer meldet nicht v' + $Version); exit 1 }
    Write-Output ('OK: Online-Installer liefert ' + $ist)
    exit 0
} finally {
    Remove-Item $ordner -Recurse -Force -ErrorAction SilentlyContinue
}
