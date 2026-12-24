# Alle Mods, die nicht aus dem ModHub kommen (eigene Mods und AutoDrive), auf einem Spieler-PC einspielen (Windows PowerShell, nur Bordmittel)
# Aufruf (PowerShell):  irm https://raw.githubusercontent.com/VitaCuraHUB/FS25_ServerRules/main/install-alle.ps1 | iex
# Was passiert: liest server-mods.json (welche Versionen der Server gerade hat), laedt die fehlenden
# Mods aus den GitHub-Releases, prueft jede SHA-256 und legt sie erst dann in den Mod-Ordner, wenn
# ALLE Downloads in Ordnung sind. Eine alte Test-Probe (FS25_HWProbe.zip) wird entfernt.
# Sonst wird nichts veraendert. Wieder entfernen: uninstall-alle.ps1
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $liste = 'https://raw.githubusercontent.com/VitaCuraHUB/FS25_ServerRules/main/server-mods.json'
    $tmpDir = Join-Path $env:TEMP ('FS25_alle-' + [guid]::NewGuid().ToString('N'))
    try {
        $profil = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\FarmingSimulator2025'
        if (-not (Test-Path $profil)) { throw 'Landwirtschafts-Simulator 25 wurde auf diesem PC nicht gefunden (Ordner "My Games\FarmingSimulator2025" fehlt). Bitte das Spiel einmal starten.' }
        $modDir = Join-Path $profil 'mods'
        $gs = Join-Path $profil 'gameSettings.xml'
        if (Test-Path $gs) {
            try {
                [xml]$x = Get-Content $gs -Raw -Encoding UTF8
                $o = $x.SelectSingleNode('//modsDirectoryOverride')
                if ($o -ne $null -and $o.GetAttribute('active') -eq 'true' -and $o.GetAttribute('directory')) { $modDir = $o.GetAttribute('directory') }
            } catch { }
        }

        try {
            $json = Invoke-RestMethod -Uri $liste -UseBasicParsing
            if ($json -is [string]) { $json = $json.TrimStart([char]0xFEFF) | ConvertFrom-Json }
        } catch { throw 'Die Mod-Liste liess sich nicht laden. Ist das Internet verbunden? Sonst bitte dem Server-Admin Bescheid geben.' }
        $mods = @($json.mods)
        if (-not $mods.Count) { throw 'Die Mod-Liste ist leer. Bitte dem Server-Admin Bescheid geben.' }
        foreach ($m in $mods) {
            if ([string]$m.datei -notmatch '^FS25_[A-Za-z0-9_]+\.zip$' -or [string]$m.sha256 -notmatch '^[0-9A-Fa-f]{64}$' -or
                [string]$m.url -notmatch '^https://github\.com/(VitaCuraHUB/[A-Za-z0-9_]+|Stephan-S/FS25_AutoDrive)/releases/download/') {
                throw 'Die Mod-Liste ist fehlerhaft. Bitte dem Server-Admin Bescheid geben.'
            }
        }

        $fehlen = @(foreach ($m in $mods) {
            $z = Join-Path $modDir $m.datei
            if (-not (Test-Path $z) -or (Get-FileHash $z -Algorithm SHA256).Hash -ne $m.sha256) { $m }
        })
        if ($fehlen.Count -and (Get-Process FarmingSimulator2025Game -ErrorAction SilentlyContinue)) {
            throw 'Das Spiel laeuft noch. Bitte den Landwirtschafts-Simulator beenden und noch einmal versuchen.'
        }

        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        foreach ($m in $fehlen) {
            $tmp = Join-Path $tmpDir $m.datei
            $gut = $false
            foreach ($versuch in 1, 2) {
                try {
                    Invoke-WebRequest -Uri $m.url -OutFile $tmp -UseBasicParsing
                    if ((Get-FileHash $tmp -Algorithm SHA256).Hash -eq $m.sha256) { $gut = $true; break }
                } catch { }
            }
            if (-not $gut) { throw ($m.datei + ' liess sich nicht richtig herunterladen. Es wurde nichts veraendert - bitte spaeter noch einmal versuchen.') }
        }

        if (-not (Test-Path $modDir)) { New-Item -ItemType Directory -Path $modDir -Force | Out-Null }
        $fertig = @()
        try {
            foreach ($m in $fehlen) {
                $z = Join-Path $modDir $m.datei
                if (Test-Path $z) { Copy-Item $z (Join-Path $tmpDir ($m.datei + '.alt')) -Force }
                $fertig += $m
                Copy-Item (Join-Path $tmpDir $m.datei) $z -Force
            }
        } catch {
            foreach ($m in $fertig) {
                $z = Join-Path $modDir $m.datei
                $alt = Join-Path $tmpDir ($m.datei + '.alt')
                try { if (Test-Path $alt) { Copy-Item $alt $z -Force } else { Remove-Item $z -Force } } catch { }
            }
            throw 'Die Dateien liessen sich nicht in den Mod-Ordner legen. Laeuft das Spiel gerade? Bitte beenden und noch einmal versuchen.'
        }

        $probe = Join-Path $modDir 'FS25_HWProbe.zip'
        if (Test-Path $probe) { try { Remove-Item $probe -Force; Write-Host 'Alte Test-Probe entfernt.' } catch { Write-Host 'Hinweis: die alte Test-Probe liess sich nicht entfernen.' -ForegroundColor Yellow } }

        Write-Host ''
        foreach ($m in $mods) {
            $neu = @($fehlen | Where-Object { $_.datei -eq $m.datei }).Count -gt 0
            Write-Host ('  ' + ($m.datei -replace '\.zip$', '') + ' ' + $m.version + ': ' + $(if ($neu) { 'installiert' } else { 'war schon richtig' }))
        }
        Write-Host ''
        Write-Host 'Fertig: Deine Mods passen zum Server.' -ForegroundColor Green
        Write-Host ('Ordner: ' + $modDir)
        Write-Host 'Alle anderen Mods laedt das Spiel beim Beitritt aus dem ModHub.'
    } catch {
        Write-Host ''
        Write-Host ('Das hat leider nicht geklappt: ' + $_.Exception.Message) -ForegroundColor Red
    } finally {
        if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
