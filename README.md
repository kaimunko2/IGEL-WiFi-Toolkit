# IGEL Aruba WLAN Field Analyzer v7.1

POSIX-`sh`-Skript (dash und BusyBox ash) fuer IGEL-Thin-Clients. Es misst
waehrend einer Begehung den WLAN-Zustand des Clients (`iw`, `ping`, `ip`),
erkennt Roaming-Ereignisse, bewertet Kandidaten-APs und kann optional
Aruba-Central-CSV-Exporte (AP-, Radio-, Client-Liste) einlesen. Das Skript
ist rein lesend: es aendert keine Netzwerk-, Treiber- oder
NetworkManager-Konfiguration. Ohne Central-Exporte funktioniert alles, die
AP-Felder bleiben dann leer bzw. `UNKNOWN_AP`.

`igel_aruba_toolkit_v7.sh` ist das unveraenderte Original. Alle
Aenderungen stehen in `igel_aruba_toolkit_v7.1.sh`.

## Kommandos

```
./igel_aruba_toolkit_v7.1.sh survey [iface] [interval] [duration_s] [ping_target] [location] [export_dir]
./igel_aruba_toolkit_v7.1.sh point  [iface] "location" [ping_target] [export_dir]
./igel_aruba_toolkit_v7.1.sh assess [iface] [export_dir]
./igel_aruba_toolkit_v7.1.sh import [export_dir] [iface]
./igel_aruba_toolkit_v7.1.sh package <run_dir>
./igel_aruba_toolkit_v7.1.sh help
```

| Kommando | Zweck |
|---|---|
| `survey` | Kontinuierliche Messung mit Live-Dashboard. `interval` ganze Zahl >= 1 (Standard 2), `duration_s` ganze Zahl >= 0 (0 = bis Ctrl+C, Standard 0), `location` Freitext (Standard `walk`). |
| `point` | Einzelmessung fuer einen Messpunkt. |
| `assess` | Geraeteanalyse (Treiber, Profil, Journal): schreibt rund 20 `*.txt`-Dateien plus `assessment-summary.txt`. |
| `import [dir] [iface]` | Nur die Central-Exporte einlesen. `iface` (Standard `wlan0`) bestimmt die eigene MAC fuer den Client-Filter. |
| `package <run_dir>` | Archiviert ein vorhandenes Laufverzeichnis (ZIP, sonst TAR.GZ). |
| `help` | Hilfe. Ohne Argument ebenfalls Hilfe (Exit 0), es wird kein Laufverzeichnis angelegt. |

`iface` ist bei `survey`, `point`, `assess` das WLAN-Interface (Standard
`wlan0`). Bei `survey`, `point` und `assess` wird `export_dir` zusaetzlich
fuer den Import genutzt; die eigene MAC stammt dabei vom gemessenen
Interface.

Umgebungsvariable `IGEL_TOOLKIT_OUTDIR`: Elternverzeichnis der Laufverzeichnisse
(Standard `/tmp`). Ergebnisse liegen in
`$IGEL_TOOLKIT_OUTDIR/igel_aruba_toolkit_<YYYYMMDD_HHMMSS>/`.

Ausgabedateien: `roaming_survey.csv`, `roaming_events.csv`, `rf_health.csv`,
`ap_neighbors.csv`, `client_history.csv`, `roaming_timeline.csv`,
`live_events.log`, `live_history.log`, `roaming_events.log`, `import.log`, `aruba_ap_inventory.map`, `aruba_radio.map`,
`aruba_clients.map`. Alle CSV-Dateien sind `;`-getrennt; Freitextfelder
werden von `;`, CR und LF bereinigt (durch Leerzeichen ersetzt).
Exportstatus `full` gilt nur, wenn der eigene Client im Client-Export
vorkommt; sonst bleibt er `ap+radio`.

### Central-Exporte

Dateien `*.csv`/`*.CSV` im Exportverzeichnis werden anhand der Kopfzeile als
`ap`, `radio`, `client` oder `unknown` erkannt (siehe `import.log`).
Der Parser versteht Felder in Anfuehrungszeichen mit Kommas, `""`,
UTF-8-BOM, CRLF, beliebige Spaltenreihenfolge und
Gross-/Kleinschreibung der Spaltennamen. Beschaedigte, leere oder unbekannte
Dateien brechen den Import nicht ab. Datenschutz: Aus der Client-Liste wird
nur die Zeile mit der eigenen WLAN-MAC (`MAC ADDRESS`) uebernommen; andere
Clients (Namen, MACs, IPs) gelangen nie in `aruba_clients.map` oder das
Archiv. Ist die eigene MAC unbekannt, wird keine Client-Zeile gespeichert.
`import.log` nennt, wie viele Client-Zeilen gelesen und behalten wurden.

## Aenderungen v7.0 -> v7.1

| Aenderung | Behobener Fehler in v7.0 |
|---|---|
| `IGEL_TOOLKIT_OUTDIR` | Ausgabe war fest in `/tmp`. |
| Funktionsspezifische Variablenpraefixe | Hilfsfunktionen ueberschrieben globale Variablen (`OUT`, `FILE`, ...); `roaming_survey.csv` blieb leer (nur Kopfzeile), Kandidatenzeilen landeten im Survey. |
| RSSI als Ganzzahl bewertet | `score_candidate`/`score_health` verglichen `-85.00` als Zahl; Abzuege griffen nicht (Score 100 statt 45). |
| Quote-aware CSV-Parser (ein gemeinsamer awk-Parser fuer AP/Radio/Client) | `awk -F','` zerlegte `"Kassel, Haus 1"`; BOM, CRLF (Rauschwert blieb leer, `\r` in den Maps) und Spaltenreihenfolge wurden nicht beherrscht; `\x`-Escapes sind nicht portabel (BusyBox). |
| Nur eigener Client wird importiert | Die komplette Client-Liste (fremde Namen, MACs, IPs) landete in `aruba_clients.map` und im Archiv. |
| `;` in `.map`-Werten durch Leerzeichen ersetzt | Felder verschoben sich in den `;`-getrennten Maps. |
| `csv_escape` in allen sechs CSV-Dateien, ohne angehaengtes Leerzeichen | Nur `roaming_survey.csv` war geschuetzt; ein `;` im Standort verschob Felder in den uebrigen Dateien; `echo` hing ein Leerzeichen an jeden Wert. |
| `package <run_dir>` | `package` archivierte ein neues leeres Verzeichnis. |
| Argumentpruefung bei `survey` (interval >= 1, duration >= 0) | Ungueltige Werte fuehrten zu Endlosschleife bzw. Fehlern ohne Meldung. |
| Archiv wird geprueft, Fehler als `FEHLER: Archiv ...` gemeldet, Pfad nur bei Erfolg ausgegeben | Fehlgeschlagenes ZIP/TAR blieb unbemerkt. |
| Ctrl+C / SIGTERM beim `survey` erzeugt trotzdem ein Archiv | Abbruch hinterliess ein nicht archiviertes Verzeichnis mit Temp-Dateien. |
| `help` und Aufruf ohne Argument legen kein Laufverzeichnis an; Aufruf ohne Argument zeigt Hilfe mit Exit 0 | v7 legte beim Laden Verzeichnis und Maps an; `shift` ohne Argument beendete dash mit Exit 2. |

## Tests

```
sh tests/run_tests.sh
```

Der Runner startet jedes `tests/test_*.sh` unter `dash` und, falls
installiert, `busybox sh`. Die Tests rufen das echte Skript ueber die CLI
auf, mit Mock-Programmen (`tests/mocks/{iw,ping,ip,clear,nmcli}`) vor dem
`PATH` und `IGEL_TOOLKIT_OUTDIR` auf ein eigenes Temp-Verzeichnis. Fixtures
liegen unter `tests/fixtures/`. Exit-Status 1 bei jedem Fehlschlag.

## Bekannte Grenzen

- Jeder Messzyklus fuehrt einen aktiven Scan (`iw ... scan`) aus. Das kann
  das Roaming-Verhalten des Clients beeinflussen. Schlaegt der Scan fehl,
  zaehlt das als 0 sichtbare Nachbar-APs.
- `retries_per_sec` wird mit dem nominellen Intervall berechnet, nicht mit
  der tatsaechlich vergangenen Zeit.
- Die Roaming-Erkennung vergleicht nur die BSSID und unterscheidet nicht
  zwischen Bandwechsel, Reconnect und echtem Roaming.
- Die Zuordnung per 5-Oktett-MAC-Praefix (Fallback, wenn die BSSID nicht
  exakt in der Radio-Liste steht) ist unbestaetigt.
- Der Health-Score ist eine nicht validierte Heuristik.
- Die Ausgabe von `assess` (NetworkManager-Profil, Journal) muss vor der
  Weitergabe geprueft werden; sie kann sensible Daten enthalten.
- Ein doppeltes Anfuehrungszeichen mitten in einem nicht in Anfuehrungszeichen
  stehenden CSV-Feld wird als Anfuehrungs-Umschaltung gewertet (Spalten
  koennen sich verschieben).
- SSIDs mit `;`, Backslash oder fuehrenden/nachgestellten Leerzeichen werden
  nicht zuverlaessig gegen den Scan abgeglichen (kann 0 sichtbare APs bzw.
  ein falsches NO_ROAM_CANDIDATE ergeben); unveraendert gegenueber v7.
- Zeilenumbrueche innerhalb von Feldern in Anfuehrungszeichen werden im
  CSV-Import nicht unterstuetzt.
- Die Tests liefen nur mit Mocks; es gab noch keinen Feldtest auf IGEL OS.
- Die Testsuite lief in dieser Umgebung nur unter `dash`; `busybox sh` war
  nicht installierbar und ist ungetestet (der Runner nutzt es automatisch,
  sobald es vorhanden ist).
