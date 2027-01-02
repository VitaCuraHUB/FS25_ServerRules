# Alle eigenen Server-Mods wieder vom Spieler-PC entfernen (Windows PowerShell, nur Bordmittel)
# Aufruf (PowerShell):  irm https://raw.githubusercontent.com/VitaCuraHUB/FS25_ServerRules/main/uninstall-alle.ps1 | iex
# Was passiert: loescht FS25_ServerRules.zip, FS25_Auftragsketten.zip, FS25_Hofwirtschaft.zip, FS25_Hofmarke.zip und FS25_Hofkatzen.zip aus deinem
# Mod-Ordner von Landwirtschafts-Simulator 25. Sonst nichts.
# AutoDrive bleibt absichtlich liegen (fremde Mod, auch ausserhalb des Servers nutzbar).
# Achtung: Ohne die Mods kannst du dem Server nicht mehr beitreten.
& {
    $ErrorActionPreference = 'Stop'
    $namen = @('FS25_ServerRules.zip', 'FS25_Auftragsketten.zip', 'FS25_Hofwirtschaft.zip', 'FS25_Hofmarke.zip', 'FS25_Hofkatzen.zip')
    try {
        $profil = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\FarmingSimulator2025'
        if (-not (Test-Path $profil)) { throw 'Landwirtschafts-Simulator 25 wurde auf diesem PC nicht gefunden (Ordner "My Games\FarmingSimulator2025" fehlt).' }
        $orte = @(Join-Path $profil 'mods')
        $gs = Join-Path $profil 'gameSettings.xml'
        if (Test-Path $gs) {
            try {
                [xml]$x = Get-Content $gs -Raw -Encoding UTF8
                $o = $x.SelectSingleNode('//modsDirectoryOverride')
                if ($o -ne $null -and $o.GetAttribute('directory')) { $orte += $o.GetAttribute('directory') }
            } catch { }
        }
        $weg = 0
        foreach ($ort in ($orte | Select-Object -Unique)) {
            foreach ($name in $namen) {
                $datei = Join-Path $ort $name
                if (Test-Path $datei) {
                    try { Remove-Item $datei -Force }
                    catch { throw 'Eine Datei liess sich nicht loeschen. Laeuft das Spiel gerade? Bitte beenden und noch einmal versuchen.' }
                    $weg++
                    Write-Host ('Entfernt: ' + $datei)
                }
            }
        }
        Write-Host ''
        if ($weg -gt 0) { Write-Host 'Fertig: Die Server-Mods sind entfernt.' -ForegroundColor Green }
        else { Write-Host 'Es war keine der Server-Mods installiert. Nichts zu tun.' -ForegroundColor Green }
    } catch {
        Write-Host ''
        Write-Host ('Das hat leider nicht geklappt: ' + $_.Exception.Message) -ForegroundColor Red
    }
}
