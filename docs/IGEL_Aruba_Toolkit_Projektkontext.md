# IGEL Aruba WLAN Field Analyzer – Projektkontext und Entwicklungsübergabe

Stand: 29.11.2026 | Letzter dokumentierter Feldtest: 08.07.2026 | Implementierter Stand: v7.0

## 1. Auftrag und Zielbild

Standardisiertes Diagnosewerkzeug für mobile Visitenwagen der Vitos IT. Es soll WLAN-Roaming, Funkversorgung und Citrix-Verbindungsstabilität nachvollziehbar untersuchen, während der Begehung unmittelbar nutzbare Informationen liefern und anschließend eine reproduzierbare technische Auswertung ermöglichen. Langfristig soll es auch für WLAN-Abnahmen an weiteren Standorten einsetzbar sein. Keine automatische Änderung produktiver Infrastruktur.

## 2. Umgebung

- DT Research DT584TC All-in-One mit IGEL OS 12.9.0, Intel Wi-Fi 6 AX200 (PCI 8086:2723), iwlwifi.
- Citrix DaaS und Citrix Workspace App; mobile Nutzung auf Stationsfluren und in Patientenzimmern.
- Aruba APs, Aruba Central, Standort KAS001, untersuchte SSID `vitosokk`. UMS 12.12.100 und Profil `OS 12 - WLAN Anpassungen` laut bisheriger Untersuchung.
- Auch Windows-11-Notebooks und Gastgeräte nutzen dieselbe Funkinfrastruktur. Änderungen an RF-Profilen dürfen nicht ausschließlich für IGEL optimiert werden.
- SSH ist nicht zwingend verfügbar. Lokale Shell, USB oder freigegebene Transferwege sind vorzusehen. Keine zusätzliche Laufzeitumgebung auf dem Client voraussetzen.

## 3. Befunde und Evidenz

### Direkt anhand vorhandener Dateien nachvollzogen

- `lspci_nn.txt`: AX200 bestätigt. `wlan-link.txt`: 5745 MHz, RSSI -46 dBm, RX 1200,9 Mbit/s, TX 907,4 Mbit/s, HE, 80 MHz. Gute Momentaufnahme, kein Ausschluss eines Treiber- oder Antennenfehlers.
- `last10min.txt`: NetworkManager protokolliert am 02.07.2026 `bgscan=simple:30:-45:300`. Der Wert ist historisch; aktuell wirksame Konfiguration erneut prüfen.
- `igel_aruba_toolkit_20260708_143700.zip`: 18 protokollierte BSSID-Wechsel zwischen 14:37:21 und 14:54:56. Ziel-RSSI bis -80 dBm, teilweise RX 6 oder 8,1 Mbit/s. Rückkehr zur vorherigen BSSID nach 45, 21, 15 und 8 Sekunden in mehreren A-B-A-Sequenzen. Das ist ein Indiz für Ping-Pong, kein Beweis ohne Bewegungsverlauf. RSSI im Ereignis ist der nach dem Wechsel erfasste Wert, nicht zwingend der Auslösewert.
- Letzte zwölf Messungen desselben Laufs: RSSI -42 bis -44 dBm, TX 245 Mbit/s, RX 680,6 bis 720,6 Mbit/s. Angezeigte Retry/s 0 bis 4, jedoch mit fehleranfälliger Zeitbasis. `NO_ROAM_CANDIDATE` erscheint auch bei -43 dBm.
- Wichtige nachträgliche Feststellung: `roaming_survey.csv` in den Archiven 134730 und 143700 enthält nur den Header. Vollständige Zeitreihen fehlen. Die jüngste Messung enthält nicht die neuen v7-CSV-Dateien; v7-Feldvalidierung ist somit nicht nachgewiesen. Frühere Aussagen über vollständige Messdaten sind zu relativieren.

### Frühere Beobachtungen und offene Hypothesen

Im Chat wurden Beacon Loss, Authentication/Association Timeouts, RSSI bis -87/-90 dBm sowie `FT: Failed to set PTK to the driver` berichtet. Letzteres ist erneut anhand des ursprünglichen Journals zu verifizieren; eine erfolgreiche FT-Schlüsselinstallation oder ein bestimmter Fallback ist nicht nachgewiesen. Sticky Client, Ping-Pong, Band Steering, ClientMatch, RF-Überlappung und Treiber/FT-Interoperabilität bleiben mögliche Ursachen. Keine belastbaren Prozentwahrscheinlichkeiten vergeben.

APs APKAS001019, APKAS001034, APKAS001040 und APKAS001042 stehen im Fokus. Die ursprüngliche Vermutung zu AP34 wurde vom Anwender auf AP19 korrigiert. Band und AP-Zuordnung sind anhand BSSID, tatsächlicher Frequenz und Central-Radioinformationen zu prüfen; keine Aussage über deaktivierte Radios allein aus einem unvollständigen Export ableiten.

## 4. Festlegungen für WLAN-Tests

- Als nächster Pilot ist 5 GHz only auf den IGEL-Visitenwagen vorgesehen, um den Einfluss großer 2,4-GHz-Zellen und bandübergreifender Wechsel zu isolieren. Umsetzung und Ergebnis sind noch nicht dokumentiert. Kein flächiger Rollout ohne Abdeckungsprüfung.
- Baseline mit unveränderter Konfiguration, anschließend jeweils nur eine Änderung: 5 GHz only, danach bei Bedarf bgscan, danach Power Save. Gleiche Route, Geschwindigkeit, Client, Last und Messziele; Hin- und Rückweg sowie stationäre Kontrollmessung.
- bgscan-Testwert `simple:5:-67:20` (kurzes Intervall 5 s, Schwelle -67 dBm, langes Intervall 20 s). Dies ist ein Testvorschlag, kein bestätigter Herstellerstandard. Schwelle steuert Scanverhalten, nicht zwingend Roaming.
- Power Save Status mit `iw dev wlan0 get power_save` prüfen; testweise deaktivieren nur nach Freigabe und mit Rollback. Keine LAR-Deaktivierung oder ungezielte Treiberänderungen.
- RF-Zielwerte als Planungsheuristik: -65 bis -67 dBm, SNR etwa 25 dB oder besser, geeignete alternative BSSID in Übergangsbereichen. Keine starre Bewertung an stationären Messpunkten.
- 20/40/80 MHz sowie AP-Sendeleistung anhand Kanalwiederverwendung, tatsächlicher Auslastung, Interferenz, Abdeckung und gemischter Clientpopulation bewerten. Keine pauschale Reduktion der Sendeleistung oder Kanalbreite. DFS-Ereignisse prüfen.
- 802.11k/v/r, OKC/PMK, ClientMatch, Band Steering, AirMatch/ARM und Authentifizierungsmodus in Central verifizieren. FT-Angebot, Clientfähigkeit und tatsächlich genutztes Verfahren getrennt behandeln.
- Erfolg anhand Paketverlust, Unterbrechungen, Citrix-Sitzungsstabilität, Verweildauer, Bandwechseln und Roaming-Ereignissen bewerten. PHY-Rate ist kein Nutzdatendurchsatz. Beacon Loss = 0 schließt kurze Ausfälle nicht aus.

## 5. Entwicklungshistorie

| Version | Inhalt |
|---|---|
| v1/v2 | Geräteanalyse, Survey, Menü, Archiv; basename-Quoting-Fehler gepatcht |
| v3 | CLI-Unterkommandos statt interaktivem read -t, POSIX-Shell |
| v4 | Central-CSV-Import, AP-Namen, Live-Datenraten |
| v5 | Detailansicht, Kandidatenliste, heuristischer Health Score |
| v6 | Dashboard, letzte zwölf Messungen, Ereignisbereich |
| v7 | Optionale Exporte, zusätzliche Roaming-, RF-, Nachbarschafts- und History-Dateien |
| v8+ | Geplant: robuste Messarchitektur, Bandstatistik, Ping-Pong, API-Connector und Reports |

## 6. Bedienung der Originalversion v7

Datei `igel_aruba_toolkit_v7.sh`, UTF-8/Unix-LF, Shell-Syntax geprüft, kein erneuter Hardwaretest. Original unverändert.

```sh
chmod +x igel_aruba_toolkit_v7.sh
./igel_aruba_toolkit_v7.sh help
./igel_aruba_toolkit_v7.sh assess wlan0 /tmp/central_exports
./igel_aruba_toolkit_v7.sh survey wlan0 2 600 "" "Station_A"
./igel_aruba_toolkit_v7.sh survey wlan0 2 600 "" "Station_A" /tmp/central_exports
./igel_aruba_toolkit_v7.sh point wlan0 "Zimmer_214" "" /tmp/central_exports
./igel_aruba_toolkit_v7.sh import /tmp/central_exports
```

Argumente Survey: Interface, Pause zwischen Messungen in Sekunden, Dauer in Sekunden (0 unbegrenzt), optionales Ping-Ziel, Standort, optionales Exportverzeichnis. Ein Lauf erzeugt `/tmp/igel_aruba_toolkit_YYYYMMDD_HHMMSS/`. Nach regulärem Ende Archiv. Ctrl+C kann die Archivierung überspringen. `package` erzeugt derzeit einen neuen Laufordner und darf nicht zur nachträglichen Archivierung verwendet werden. Stattdessen vorhandenen Ordner manuell packen:

```sh
cd /tmp
 tar -czf igel_aruba_toolkit_RUNID.tar.gz igel_aruba_toolkit_RUNID
```

RUNID durch tatsächlichen Zeitstempel ersetzen. Vor Weitergabe Dateien und Archiv auf Inhalt und sensible Informationen prüfen. `/tmp` ist nicht dauerhaft.

## 7. Central-Daten und Importvertrag

Exporte sind optional, unabhängig voneinander und dürfen niemals Voraussetzung für eine Begehung sein. Keine API-Pflicht. v7 importiert bei Angabe eines Verzeichnisses CSV-Dateien anhand von Headern, nicht Dateinamen. Automatische Verzeichnissuche ohne Argument ist noch nicht implementiert.

Vorliegende Originalexporte:

- `KAS001_export_ap_list_1783506283588.csv`: DEVICE NAME, MAC, MODEL, SITE, GROUP, FIRMWARE VERSION, CLIENTS, LLDP NEIGHBOR, LLDP PORT, SERIAL, STATUS u.a.
- `export_radio_list_1783506859515.csv`: ACCESS POINT, STATUS, RADIO MAC ADDRESS, BAND, BANDWIDTH, CHANNEL, UTILIZATION (%), CHANNEL CHANGES, POWER (dBm), POWER CHANGES, NOISE FLOOR (dBm).
- `export_unified_clients_1783506842528.csv`: CLIENT NAME, MAC ADDRESS, AP NAME, AP MAC ADDRESS, SSID, BSSID, CHANNEL, BAND, MAX SPEED, TX SPEED, RX SPEED, SNR, CLIENT HEALTH, AUTH STATE, KEY MANAGEMENT, AUTHENTICATION, LAST SEEN TIME, CAPABILITIES u.a.

Zusätzlich gewünscht: SSID- und RF-Konfiguration, ClientMatch/AirMatch, Client-Event-Timeline, DFS/Radar, RF-Zeitreihen. Screenshots zulässig, wenn CSV nicht verfügbar. Central-Werte sind Export-Snapshots, keine Live-Messungen. Zeit, Quelle, Zuordnungsqualität und fehlende Werte sichtbar machen. Kein beliebiger MAC-Präfix als bestätigte AP-Zuordnung; exakte BSSID-Zuordnung bevorzugen, Konflikte markieren. AP-Namen vollständig anzeigen. Frequenz und Kanal aus dem Client getrennt von Central-Daten halten.

## 8. Priorisierte technische Weiterentwicklung

### P0: Datenintegrität und Betriebssicherheit

- Shell-Variablenscope korrigieren: POSIX-Funktionen teilen globale Variablen; insbesondere `OUT` wird durch Hilfsfunktionen überschrieben. Dies ist ein konkreter Codeverdacht für die Header-only-CSV und muss durch Tests bestätigt werden. Alle Messzeilen, Nachbarn und Ereignisse vollständig persistieren; feste CSV-Schemata und Zeilenzahl prüfen.
- Eindeutige Run-ID, konfigurierbarer Ausgabeort, SIGINT/SIGTERM-Behandlung, Archivprüfung, kein leeres Archiv. Fehlerausgaben erfassen, fehlende Programme und Berechtigungen erkennen.
- CSV-Parser mit Quotes, eingebetteten Kommas, BOM, CRLF, alternativen Headern und Spaltenreihenfolgen. Unvollständige und unbekannte Dateien protokollieren; Duplikate und Konflikte nicht stillschweigend auflösen.
- Keine kompletten NetworkManager-Profile, PSKs, Tokens, Benutzernamen oder fremden Clientlisten in weitergegebenen Reports. Datenminimierung, Redaction und manuelle Freigabe. Read-only-Collector ohne Konfigurationsänderungen.

### P1: Messqualität und Live-Dashboard

- Standardmäßig Scan-Cache (`iw ... scan dump`, sofern unterstützt) mit Alter/Status verwenden. Aktive Scans nur explizit oder getrennt und sparsam, da sie das Roaming beeinflussen können. Scanfehler nicht als fehlende Nachbar-APs interpretieren.
- Link-Messung, Event-Erfassung und Ping unabhängig voneinander; monotone Zeitbasis. Retry-Deltas nur bei gleicher Assoziation und gültiger Baseline; reale verstrichene Zeit, TX-Pakete und Failed-Deltas berücksichtigen. Fehlende Werte nicht als Null behandeln.
- BSSID-Wechsel, Bandwechsel, Disconnect/Reconnect und AP-Wechsel unterscheiden. `iw event -t` bzw. verfügbare Supplicant-/Journal-Ereignisse erfassen. Roaming-Dauer nur bei geeigneten Zeitstempeln; Polling liefert lediglich Grenzen/Schätzungen. Grund nicht ohne Beleg zuweisen.
- Live-Ansicht mit festem Status, vollständigem AP-Namen, Band, RSSI, TX/RX, MCS/NSS, Retry, RTT, Top-Kandidaten nach Band, Rolling History und dauerhafter Liste der letzten zehn Roaming-Ereignisse. Kompakter Modus für kleine Terminals; ANSI optional, keine read -t-Abhängigkeit. Vollständiges Log unabhängig vom sichtbaren Ausschnitt.
- Sticky-Verdacht nur bei schwacher Verbindung und wiederholt frischem, deutlich besserem Kandidaten derselben SSID. Ping-Pong A-B-A innerhalb konfigurierbarer 30–60 s markieren; Bewegung als mögliche Erklärung berücksichtigen. Statistiken je Band, AP und Übergang; Verweildauer, Roamings/min, Paketverlust.
- Health Score derzeit lediglich unvalidierte Heuristik; keine Prozentwerte als objektive WLAN-Güte oder Herstellerbewertung darstellen. Niedrige PHY-Rate allein nicht bestrafen. `rf_health.csv` enthält derzeit Client-Health statt eigenständigem RF-Score. Kandidaten nach RSSI und verfügbarer Evidenz, nicht als sichere Roamingentscheidung bewerten.

### P2: Offline-Analyse und optionaler Central-Connector

- Leichtgewichtiger POSIX-Shell-Agent auf IGEL; Python-Analyse auf Administrations-PC oder zentralem Server. Keine Python-/Container-Verfügbarkeit auf IGEL voraussetzen.
- Optionaler Read-only-Central-Connector außerhalb des Thin Clients. Dedizierte Service-Identität, minimaler Rollen-/Standortscope, Secret Store, TLS-Prüfung, keine Zugangsdaten auf Visitenwagen. Central-Generation, Tenant, API-Endpunkte und tatsächliche Rollen vor Implementierung verifizieren. Rate Limits, Pagination, Cache, Backoff und Zeitstempel berücksichtigen. CSV-Offline-Modus bleibt vollständig erhalten.
- HTML-Report mit RSSI-, TX/RX-, Retry- und Ereignisverlauf, AP-Übergangsmatrix, RF-Snapshot, Datenqualitätsbericht und priorisierten Maßnahmen. PDF optional. Heatmap nur mit Grundriss und Positionsdaten. Citrix ICA RTT/EDT nur aus geeigneter Telemetrie, Ping nicht als ICA RTT ausgeben.

## 9. Abnahmekriterien für nächste Version

1. Syntaxprüfung und automatisierte Mock-Tests; anschließend echter IGEL OS 12 Feldtest.
2. Survey ohne Export, mit jedem einzelnen Export, mit allen drei, mit umbenannten Dateien und beschädigter CSV erfolgreich.
3. Messzeilen und Nachbarn stimmen mit Rohdaten überein; keine Spaltenverschiebung; unbekannte BSSIDs bleiben nachvollziehbar.
4. Simulierte AP-Wechsel, Counter-Reset, Disconnect, Ping-Ausfall und Scanfehler korrekt erfasst; keine erfundene Millisekunden-Roamingdauer.
5. Reguläres Ende und Ctrl+C erzeugen gültiges Archiv mit Messdaten; Fehler klar angezeigt.
6. Vergleichsmessung Dualband vs. 5 GHz only unter gleichen Bedingungen, inklusive Windows-11-Kontrollmessung und Citrix-Test.
7. Keine Secrets in exportierten Dateien; keine produktiven Änderungen durch den Collector.

## 10. Arbeitsauftrag für eine weiterführende KI

Original v7 und vorhandene Messarchive zuerst prüfen. P0 vor neuen Features umsetzen, insbesondere den CSV-Verlust reproduzieren. Änderungen versionieren, Tests mitliefern und bekannte Grenzen explizit dokumentieren. Keine wiederholten bloßen Roadmap-Vorschläge statt tatsächlich angeforderter Implementierung. Herstellerangaben bei konkreten IGEL-/Aruba-Konfigurationspfaden und API-Berechtigungen anhand aktueller Dokumentation verifizieren. Die 5-GHz-Pilotentscheidung und der optionale Charakter sämtlicher Central-Daten sind verbindliche Projektvorgaben. Ursachenhypothesen bleiben bis zur kontrollierten Vergleichsmessung offen.
