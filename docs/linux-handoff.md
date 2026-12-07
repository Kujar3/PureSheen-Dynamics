# Linux-Umsetzung: Arbeitsstand und Restarbeit

Stand: 27.11., Sitzung 2. Diese Datei ist der Übergabe-Zustand für eine neue Sitzung.
Die Messwerte selbst stehen in `docs/linux-deploy-analyse.md` (197 Zeilen, mitgecommittet).

## Sitzung 3 (07.12.) - kurze Fortsetzung

Repo: `linux-port` = 13 Commits über `upstream/main` (`c1457df`; upstream seither unverändert,
siehe `git log c1457df..upstream/main --oneline` - leer). Fernbedienung: `upstream` = Kujar3,
`fork` = millerlight/PureSheen-Dynamics. **Nichts gepusht.** Der Zweig ist ein Fast-Forward auf
dem Fork, PR also ohne Konflikte möglich.

Neu in dieser Sitzung: der State-Roundtrip-Fix (`bbe1260`, `sameValue` tolerante Vergleich
plus `writeReloadStableValues()` für die 3953 Parameter) und der getrennte Bridge-Pfad
(`51a37b4`). Gebaut und gelaufen ist davon **nur `CoreTests`**: 709 Prüf-Fälle, 0 Fehler, 0 Warnungen,
mit dem Fix im Quellbaum. Das sagt wenig - `CoreTests` enthält gar keine JUCE-Quellen
(`CMakeLists.txt:252`), die drei geänderten Dateien in `src/plugin/` werden dabei nicht kompiliert.
Offen bleiben damit: `PureSheenDev` (selftest/bridgetest/importtest/automationtest - das fährt die
State- und Parameter-Tests), `ProbeTool` und clap-validator an den 20 CLAPs, pluginval, und die
428 gemessenen Fälle der 3953 (`docs/linux-state-bulk-report-2026-11-27.md:117`).

Wichtig für den PR: `linux.yml` und `macos.yml` kennen nur `workflow_dispatch` und Tag-Push
(`linux.yml:7-20`), **keinen `pull_request`-Trigger**. Ein PR läuft also von selbst gar nicht.

## Kurzfassung

Linux läuft. Kein CMake-Wechsel, keine Ports in `src/` außer einer Stelle. Alles gebaut:
20 VST3, 20 CLAP, Standalone, Connector-Helfer. Alle Tests grün, und die Wirte-Prüfer sind
über **alle** Produkte gelaufen: pluginval Strenge 10 20× SUCCESS, clap-validator 20× 44
Prüfungen 0 Fehler — auch der eine Parameter, der in Sitzung 1 noch hängen geblieben war
(Sitzung 2, unten). Verbleibende Arbeit: Warnungen aufräumen, ein echter CI-Lauf mit den
Prüfern, und Verpackungsformen für Verwaltungen (`.deb`, AppImage).

## Repo-Zustand

Zehn Commits auf `main` (sechs aus Sitzung 1, fünf aus Sitzung 2, davon einer nur Doku);
Arbeitsbereich sauber, **nichts gepusht**. `origin` ist
`https://github.com/Kujar3/PureSheen-Dynamics.git`, das Repo gehört nicht uns.

    917da4c Linux: the installer installs every module the package ships, not only the suite
            scripts/install-plugin.sh
    cb74dd9 Linux: the CI pluginval step never validated a plugin, and the full checker sweep
            .github/workflows/linux.yml
    77e0177 Linux: the pluginval command as it actually runs, and the half-written .so trap
    4735107 Linux: the state round trip is closed, with the route that found it
    bbe1260 Linux: a saved state reloads exactly what the host reads
            src/plugin/PluginState.cpp  src/plugin/PluginProcessor.cpp
            tools/clapstate/ProbeTool.cpp  CMakeLists.txt
    b6cf0db Linux: handover notes for the next session
    04398dc Linux: what the port costs, with the numbers measured today
    add3460 Linux: CI builds, tests, packages and uploads the plugins
    2b5f568 Linux: packaging and installing a complete build
    51a37b4 Linux: the connector helper looks next to the settings file, and in /usr/local/bin

Plan für später (bewusst noch nicht gemacht): eigener Fork, dann

    git remote add myfork https://github.com/<dein-konto>/PureSheen-Dynamics.git
    git push -u myfork main

oder, ohne eigenen Zugang: `git format-patch c1457df..main` bzw.
`git bundle create puresheen-linux.bundle c1457df..main`.

## Was verifiziert ist (dieselbe Sitzung, Ubuntu 24.04, gcc 13)

| Prüfung | Ergebnis |
|---|---|
| `ninja PureSheenSingles` | 33/33 Ziele, 0 Fehler, 20 VST3 + 20 CLAP + Standalone + Bridge |
| `CoreTests` | 709 Prüffälle, 0 Fehler |
| `PureSheenDev selftest` | 1147 Produkttests, 386 Selbsttests, 0 Fehler; kein Heap im `processBlock` |
| `tools/bridge/test_bridge.py` | 696 bestanden (erster Lauf überhaupt; der CI-Schritt dazu lief nie, siehe Falle unten) |
| `PureSheenDev bridgetest` / `importtest` / `automationtest` | 128 bestanden / alle bestanden / 99 bestanden |
| pluginval, Strenge 10, alle 20 VST3 (lokal) | 20× SUCCESS, je 25 Prüfgruppen (Editor über das laufende X11, DISPLAY=:10.0) |
| clap-validator, alle 20 CLAPs, `--in-process` | 20× 44 Prüfungen, 0 Fehler. Pro Modul eine Warnung und 11 übersprungen: die Warnung kommt aus `state-invalid-random` (3×1 MB Zufallsbytes, der Wrapper meldet einen erfundenen `plugin_id` — gewollt, prüfen soll nur "kein Absturz"), die Übersprünge sind Note-/FX-Prüfungen für Features, die es bewusst nicht gibt |
| ProbeTool, Suite / Dynamic EQ / Multiband / Passive EQ | 926 / 198 / 147 / 44 Parameter: 0 Verschiebungen über `set → proc → save → load → proc2 → resave`, Zweitsave byte-identisch |
| Paket | `dist/PureSheen-Complete-1.3.0-Linux.tar.xz`, 240 MB, 111 Einträge, 43 s |
| Installierer | aus `build-linux` und aus dem Paketlayout, je 20 VST3 + 20 CLAP (40 Kopien in der Ablage), `--only vst3`, `--only clap`, Update-Lauf ohne `.old`-/`.new`-Reste und ohne gebrochene Links, `--system` ohne Root bricht korrekt ab, `--from /tmp/nope` bricht ab; ein verlinktes Modul besteht `clap-validator` |

## Buildumgebung: so sieht sie hier aus

Die Checkout liegen dauerhaft unter `~/JUCE` (früher `/tmp/psprobe` - das war nach einem
Neustart weg). Holen, aktualisieren, Status:

    ~/JUCE/installer/setup-juce.sh              # 8.0.16-security und 9.0.6, Links ~/JUCE/8 und ~/JUCE/9
    ~/JUCE/installer/setup-juce.sh --list       # netzfrei; --update zieht nach, --force holt neu

Entwicklungsdateien: auf Ubuntu 24.04.5 fehlte für den Build nur ein Trio

    sudo apt install libxrandr-dev libxinerama-dev libxcursor-dev

den Rest (ALSA, freetype, fontconfig, X11/Xext/Xrender, GL) bringt das System schon; `x11proto-dev`
existiert unter diesem Namen, wird aber von der CI-Liste in `.github/workflows/linux.yml:55` gar
nicht genannt. Ein eigener `prefix/`-Ordner mit `-I`/`-L`-Schaltern ist damit überflüssig.

    cmake -G Ninja -S . -B build-linux -DCMAKE_BUILD_TYPE=Release -DPURESHEEN_CLAP=ON \
      -DJUCE_PATH=$HOME/JUCE/8
    cmake --build build-linux --target CoreTests -j 6

Zeigt `build-linux/CMakeCache.txt` noch ein altes `JUCE_PATH` (z.B. `/tmp/psprobe/JUCE`), hilft
`rm -rf build-linux/JUCE` plus ein neuer Configure-Lauf - der übrige Buildordner bleibt benutzbar
(`juceaide` ist der eingeklemmte Unterbau mit eigenem Cache).

Wichtig: `-j 6` statt `-j 24` (beim Neubau mit LTO hier: `-j 2`). Ein anderer Prozess (ein LLM mit 55 GB) belegt den Rechner;
bei voller Parallelität bleiben ~2 GB übrig und LTO-Links bringen 0-Byte-Ausgaben oder
abgebrochene Builds. Die LTO-Warnung `using serial compilation of 128 LTRANS jobs` ist
normal, aber teuer an Speicher; `PURESHEEN_LINK_JOBS=2` in der CI ist die Antwort dort.

CLAP braucht den Pin und den Patch (beides eingecheckt bzw. im Repo):

    third_party/clap-juce-extensions  bei 7adee3a1bd4684d4caa5601100e364abccff4b4d, clap 1.2.7
    git -C third_party/clap-juce-extensions apply ../scripts/clap-juce-extensions-state-rescan.patch

Hilfsmittel, die in `/tmp/psprobe` liegen (ebenfalls neu zu holen):

    /tmp/psprobe/clapval/clap-validator     v0.4.1-127-g152b982 (ubuntu-22.04-Freigabe)
    /tmp/psprobe/pluginval/pluginval        pluginval 1.0.6 für Linux (freistehend, kein Starter)
    Logblätter: vst3-build.log, tools-build.log, clap-build.log, pluginval.log,
                singles-build.log, singles-build2.log, clone.log

## Nachbau der Prüfungen

    cd build-linux && ./CoreTests
    ./PureSheenDev_artefacts/Release/PureSheenDev selftest        # 386, dauern etwa 200 s
    ./PureSheenDev_artefacts/Release/PureSheenDev bridgetest
    ./PureSheenDev_artefacts/Release/PureSheenDev importtest
    ./PureSheenDev_artefacts/Release/PureSheenDev automationtest
    # Der Verbindungstest braucht beide Programme als Argumente (im Repo-Ordner aufrufen):
    python3 ../tools/bridge/test_bridge.py \
      ./PureSheenBridge_artefacts/Release/PureSheenBridge \
      ./PureSheenDev_artefacts/Release/PureSheenDev
    # pluginval. Kein xvfb-run installiert; ein Bildschirm läuft schon (DISPLAY=:10.0),
    # und der CI-Schritt benutzt denselben Aufruf ohne Starter. Der Pfad ist das LETZTE
    # Argument; mit --validate davor antwortet pluginval "Expected a plugin path for the
    # --validate option" und prüft nichts.
    /tmp/psprobe/pluginval/pluginval --strictness-level 10 --timeout-ms 30000 \
      --output-file /tmp/pluginval-suite.txt \
      "build-linux/PureSheen_artefacts/Release/VST3/PureSheen Dynamics.vst3"
    # pluginval über alle zwanzig VST3 (erkennt nur den Ordner der .vst3, nicht ihren Inhalt —
    # deshalb ls -d, sonst landet "Contents" als Pluginpfad):
    while IFS=, read -r id name _; do [ -n "$id" ] || continue
      if [ "$id" = suite ]; then t=PureSheen; else t="PureSheen_$id"; fi
      plug=$(ls -d "build-linux/${t}_artefacts/Release/VST3/$name.vst3" 2>/dev/null)
      [ -d "$plug" ] || continue
      /tmp/psprobe/pluginval/pluginval --strictness-level 10 --timeout-ms 30000 "$plug" \
        > "/tmp/pv-$id.log" 2>&1; echo "$id $(tail -1 "/tmp/pv-$id.log")"
    done < <(tail -n +2 installer/products.csv)
    # pluginval niemals laufen lassen, während ninja an derselben .so schreibt: die halbfertige
    # Datei lädt, und der Bericht lautet "No types found" statt einem echten Ergebnis.
    # clap-validator, alle 20, über die Produktliste:
    while IFS=, read -r id name _; do [ -n "$id" ] || continue
      if [ "$id" = suite ]; then t=PureSheen; else t="PureSheen_$id"; fi
      /tmp/psprobe/clapval/clap-validator validate --in-process \
        "build-linux/${t}_artefacts/Release/CLAP/$name.clap" 2>&1 | grep "tests run"
    done < <(tail -n +2 installer/products.csv)
    # Zustand hin und zurück, ohne einen Wirt: ProbeTool (diagnostisch, wird nicht ausgeliefert).
    build-linux/ProbeTool_artefacts/Release/ProbeTool "<plugin.clap>" --random --process
    build-linux/ProbeTool_artefacts/Release/ProbeTool "<plugin.clap>" --list   # Parameter ansehen

    bash scripts/package-linux.sh build-linux dist     # -> dist/PureSheen-Complete-1.3.0-Linux.tar.xz
    bash scripts/install-plugin.sh                     # oder --from dist/PureSheen-Complete-<version>-Linux
    # Probefahrt ohne den echten Rechner anzufassen: danach 20 verlinkte VST3 und 20 CLAP.
    HOME=/tmp/fakehome bash scripts/install-plugin.sh --from <ordner>

## Sitzung 2: der eine Parameter, der einen Zustand nicht überlebte

Ausgangspunkt (Sitzung 1): `clap-validator validate` meldete bei der Suite drei Fehler,
immer derselbe Parameter —

    Match EQ Low Cutoff (B) (meq.b.lo, clap id 3711867268)   20.00 (0.0000) vs 20.04 (0.0734)

Der Validator sagt nur, dass der gespeicherte Zustand nicht wieder herauskommt, nicht an
welchem Schritt der Wert verschwindet. Entschieden ist die Frage mit einem kleinen
eigenen CLAP-Host: `tools/clapstate/ProbeTool.cpp` (Ziel `ProbeTool`, nur POSIX, dlopen auf
eine fertige `.clap`, ohne JUCE — er sieht das Plugin genau wie eine DAW). Er setzt Werte,
speichert, lädt in eine frische Instanz und druckt, welche Werte zwischen `set`, `proc`,
`save`, `load`, `proc2` und `resave` wandern:

    cd build-linux && ninja ProbeTool
    ./ProbeTool_artefacts/Release/ProbeTool \
      "PureSheen_artefacts/Release/CLAP/PureSheen Dynamics.clap" --set "Low Cutoff (B)=0.0001"

Zeile für Zeile: der gespeicherte Wert war richtig, die frische Instanz behielt ihre
Voreinstellung. Der Ladevorgang hatte den Parameter gar nicht gesetzt.

Ursache A — `psplug::sameValue` in `src/plugin/PluginState.cpp`. Beim Laden vergleicht
dieser Helfer den gespeicherten Wert mit dem, was die frische Instanz gerade hält, und
überspringt einen Parameter, der "schon gleich" ist. Die Toleranz war
`1e-5 × (max − min)` **im plain-Wert**: bei 20 Hz .. 20 kHz sind das 0,2 Hz. Ein
gespeicherter Low Cutoff von 20,04 Hz galt damit gegen die Voreinstellung 20 Hz als
identisch und wurde nicht gesetzt. Auf einer logarithmischen Kurve ist ein Abstand in
plain-Werten am flachen Ende maßstabslos groß und am steilen viel zu klein. Jetzt wird die
Toleranz auf der Kurve gemessen, die auch der Host adressiert (`|norm(a) − norm(b)| ≤
1e-5`, dieselbe Formel wie `range.setSkewForCentre`); lineare Bereiche behalten ihr
Verhalten. Nebenbei ist damit ein Wert am unteren Rand nicht mehr "gleich", der eine
echte Stufe weiter ist — bei 20 Hz ist 1 ULP = 1,9e-6 Hz = 7e-7 des 0..1-Bereichs.

Ursache B — `writeReloadStableValues` in `src/plugin/PluginProcessor.cpp`. Der gespeicherte
Wert kam aus dem APVTS-ValueTree, und dem Baum fehlt manchmal die allerletzte Änderung:
JUCE verwirft in der Parameter-Meldung Änderungen, die unter der Maschinengenauigkeit des
aktuellen Werts liegen (relativ, hier 2,4e-6), und eine ULP-Stufe auf einer Log-Kurve ist
kleiner als diese Grenze. Bei 20 Hz stand im Baum die alte Zahl, während der Host über
CLAP längst die neue las. Die Saveroute liest den Wert jetzt aus dem Parameter-Objekt und
schreibt den Fixpunkt des Rundlaufs `normiert → plain → normiert` in den Zustand, damit
Save → Load → Save byte-identisch wird. Nur auf dieser Route: interne Rundläufe (Presets,
Snapshots, Undo, Assistent, `importChains`) bleiben unberührt. Zusätzlich steht an der
Ladestelle (`PluginProcessor.cpp:1198`) ein Kommentar, welche Toleranz dort überspringt.

Die beiden Verdächtigen aus Sitzung 1 sind damit vom Tisch: `orderRegion(2^(1/6))` in
`src/dsp/ParamTable.cpp:1220-1232` bleibt unverändert (sie legt die unterste Stufe nur
genau auf die Bereichsgrenze, und genau dort fiel der Fehler auf), und im CLAP-Wrapper ist
nichts geändert worden. Der Fehler hing an der Kurve, nicht am Modul: in der Suite fiel
nur dieser eine Parameter auf, und `PureSheen Equalizer` (kein Knick im Regelbereich)
bestand alle Prüfungen auch vor dem Fix.

Ergebnis nach Neubau, mit demselben Werkzeugstand:

- `clap-validator validate` Suite: 44 Prüfungen, **0 Fehler**, 1 Warnung, 11 übersprungen.
  Die Warnung stammt aus `state-invalid-random` (der Wrapper meldet einen erfundenen
  `plugin_id` in 3×1 MB Zufallsbytes — genau das will die Prüfung: kein Absturz), die
  Übersprünge sind Note-/FX-Prüfungen für Features, die es bewusst nicht gibt. Vorher: 3
  FAILED (state-reproducibility basic / byte-exact / buffered).
- `clap-validator validate` `PureSheen Match EQ`: 0 Fehler.
- `clap-validator validate`, alle 20 CLAPs: 20× 44 Prüfungen, 0 Fehler.
- pluginval Strenge 10, alle 20 VST3: 20× SUCCESS, je 25 Prüfgruppen.
- `ProbeTool --random --process --repeat 2` auf der Suite: 926 Parameter, 0 echte
  Verschiebungen, Zustand nach dem zweiten Durchlauf byte-identisch. Bei Dynamic EQ,
  Multiband und Passive EQ ebenso (198 / 147 / 44 Parameter).
- `PureSheenDev selftest`: 386 Selbsttests, 0 Fehler (200 s); `CoreTests` 709,
  `bridgetest` 128, `importtest`, `automationtest` 99 und `tools/bridge/test_bridge.py` 696
  alle fehlerfrei — der Verbindungstest lief dabei zum ersten Mal überhaupt.

Eine Restverschiebung, bewusst nicht behoben: drei Parameter kehren aus dem Zustand um
5–6 ULP zurück (≈ 2e-8 im normierten Wert, angezeigter Text identisch). Der Rundlauf
`normiert → plain → normiert` ist auf geknickten Bereichen nicht exakt umkehrbar, und der
Zustand speichert bewusst den plain-Wert (lesbar, versionsstabil). `clap-validator`
akzeptiert das; `ProbeTool` weist solche Werte separat als `curve` aus, damit echte Fehler
sichtbar bleiben. Ebenso bewusst nicht geändert: der Probe-Host setzt bei `--random` für
geknickte (stepped) Parameter nur ganze Zahlen — ein 0,03 für einen Schalter ist ein Wert,
den kein Host senden kann, und das Schnappen beim Laden wäre ein vom Werkzeug erfundener
Fehler.

## Nachtrag: der Installierer kannte nur die Suite

Das Paket legt zwanzig Module in `VST3/` und `CLAP/`, `install-plugin.sh` aber hatte einen
festen Pfad auf `PureSheen Dynamics.vst3` / `.clap`. Ein Wirt, der `~/.vst3` durchsucht, fand
damit **ein** Plugin; die neunzehn Einzelmodule lagen im Paket, ohne Weg hin. Ebenso in einer
build-Umgebung: dort liegt jedes Ziel in seinem eigenen `<target>_artefacts/Release`, der
Skriptansatz nahm den ersten Treffer (`PureSheen_artefacts/Release`) und ließ alles andere
liegen — meldete "1 plugin staged", obwohl 40 Dateien da waren.

Jetzt: `scripts/install-plugin.sh` sammelt erst alle Wurzeln (`$from` und
`$from/*_artefacts/Release`, jeweils `VST3/` und `CLAP/`) und installiert jede gefundene
`.vst3` und `.clap` nach dem bisherigen Muster — eine Kopie in `~/.local/share/PureSheen-
Dynamics`, Symlinks in alle Suchordner, altes Glied bleibt bis das neue sitzt. Die Reihenfolge
ist Suite zuerst, dann alphabetisch nach Ziel. Das Connector-Hilfsprogramm wird jetzt auch aus
dem Paketlayout gefunden (`Claude connector (optional)/PureSheenBridge`), nicht nur aus dem
build-Ordner.

Geprüft mit einem leeren `HOME` (`HOME=/tmp/ih bash scripts/install-plugin.sh …`): Paketlayout
und build-Verzeichnis ergeben je 20 VST3 + 20 CLAP, 40 Kopien in der Ablage, ein
Hilfsprogramm; `--only vst3` und `--only clap` je 20; zweiter Lauf (Update) ohne `.old`-,
`.new`-Reste und ohne gebrochene Links; ein nicht vorhandener Ordner und `--system` ohne Root
brechen mit Meldung ab. Ein über den Link installiertes Modul besteht `clap-validator validate
--in-process` (44 Prüfungen, 0 Fehler) — der Link ist also für Wirte sichtbar und benutzbar.

Nicht geändert: `scripts/install-plugin.ps1` (Windows) installiert weiterhin nur die Suite, und
die macOS-Pakete kennen kein Skript zum Ablegen — dort liegt die Anleitung als Textdatei im
Paket. Nachziehen, wenn die Einzelmodule auf Windows genauso erreichbar sein sollen.

## Nachtrag: die Verbindung ist kein Claude-Ding

Der Connector (`PureSheenBridge`) ist ein normaler MCP-Server über stdin/stdout; „Claude“ steckt nur in Menütext,
Beschriftung und Ordnername. Jeder Klient, der einen MCP-Server über stdin/stdout starten kann, kann die Suite steuern
(Cursor, Windsurf, Codex CLI, Gemini CLI, jeder MCP-SDK-Klient). `initialize` gibt dem Klienten die Protokollversion
zurück, die er nennt (vier bekannte), nur die `tools`-Fähigkeit und die Dienstanweisung; Ergebnisse kommen als
`content[].text` mit einzeiligem JSON auf vier Nachkommastellen. 35 Werkzeuge; `--tools` listet sie. Die Gegenstelle im
Plugin hat nur die Suite, die neunzehn Einzelmodule haben keine. Der einzige Schutz ist das Token in der
Registrierungsdatei im Einstellungsordner, deshalb lauscht das Plugin nur auf `127.0.0.1`, und der Schalter
(Optionen > Claude) ist aus, bis er eingeschaltet wird — gemeinsam für alle Instanzen und alle Klienten, maximal vier
Verbindungen zugleich.

Alles davon steht jetzt in `docs/claude-connector.md` (englisch, neben dem README-Abschnitt „Working with Claude“),
davor war es nur im Code kommentiert. Die Datei liegt im Paket und in der Mac-Streuordner neben dem Helfer
(„About the connector (any MCP client).txt“); in den Windows-Klemmblock der Manuell-Zip kam ein Satz dazu, der
Zip-Eintrag der Datei selbst nicht (PowerShell hier nicht ausführbar). Beim Linux-Text strich eine Zeile, die
„der Helfer braucht Python 3“ behauptete — `ldd` am Helfer zeigt nur libc, libm, libstdc++. Die zwei Menüpunkte unter Optionen > Claude setzen übrigens genau das aufs
Klemmbrett, was auch ein anderer Klient braucht: einen `mcpServers`-Block.

## Noch zu tun, in sinnvoller Reihenfolge

1. **Warnungen vor `-Werror`.** 560 Stellen, davon 389 `-Wfloat-equal`, dazu
   `-Woverloaded-virtual` (auch in `src/plugin/Bridge.cpp` bei `getParameter`),
   `-Wswitch-enum`, `-Wsign-conversion`. CI läuft bewusst ohne `-Werror`.
2. **Ein echter CI-Lauf mit den Prüfern.** Der pluginval-Schritt in
   `.github/workflows/linux.yml` hatte eine kaputte Argumentreihenfolge und hat deshalb nie
   ein einziges Plugin geprüft (Eintrag in den Fallstricken). Jetzt ist er berichtigt und
   prüft nach, ob wirklich Testgruppen gelaufen sind. Nach dem ersten Lauf mit
   `inputs.validators: true` die hochgeladenen Berichte ansehen.
3. **Windows/macOS gegenprüfen.** Die Codeänderungen von Sitzung 1 und 2 stecken in
   `#if JUCE_LINUX` bzw. in sharedem Code (`PluginState.cpp`) — der zweite Teil braucht
   einen Lauf der bestehenden Workflows, bevor er auf den Mac-Zweig trifft.
4. **Verpackungsformen.** `.deb` (oder AppImage/Flatpak) für Rechnerpflege; die
   jetzige Grundlage (Streuordner + `install-plugin.sh`, seit dem Nachtrag alle zwanzig
   Module) funktioniert ohne sie. Auf Windows dieselbe Installation auf alle Module
   nachziehen, falls gewünscht.
5. **Optionen, nicht angefangen:** LV2/LADSPA, natives ARM64, eine Seite
   `docs/linux-support.md` im Repo (die gibt es nicht; die Anleitung für Anwendende ist
   `installer/Linux-How-to-install.txt` im Paket, englisch wie die macOS-Version).

## Fallstricke, die schon Geld gekostet haben

- `readelf -h` schreibt die Feldnamen in der aktuellen Locale; auf einem deutschen System
  „Maschine:“. Jede Prüfung, die nach `Machine:` greppt, braucht `LC_ALL=C`. Sonst fällt
  sie still durch.
- pluginval nimmt den Pluginpfad als **letztes** Argument. Mit `--validate` davor will es den
  Pfad direkt hinter `--validate` sehen und antwortet auf alles: "Expected a plugin path for
  the --validate option" — Exit-Code 1, keine Testgruppe, keine Aussage über das Plugin. Da
  der CI-Schritt auf `continue-on-error` steht, sah der Job trotzdem grün aus und hat
  zwanzigmal nichts geprüft. Der Workflow ruft pluginval jetzt ohne `--validate` auf und
  verlangt anschließend `Completed tests in` im Protokoll, damit ein leerer Lauf nicht als
  Erfolg zählt.
- `m="$(readelf … | sed …)"` beendet mit `set -euo pipefail` das Skript an der
  Zuweisung — **bevor** die Fehlermeldung ausgegeben wird. Deshalb `|| true` an der
  Zuweisung. Genau das war der erste, verstummte Abbruch mit Code 1.
- In einer `.vst3` heißt die Datei auf Linux `<Name>.so` unter `Contents/x86_64-linux/`,
  nicht `<Name>` wie auf macOS; die Paketprüfung hat sonst „hält keine Binary“ gemeldet.
- `xz` auf Stufe 6 (Vorgabe von `tar -cJf`) braucht bei 758 MB unter Last rund 12
  Minuten. `xz -T2 -3` sind 43 Sekunden bei wenigen MB mehr.
- `globalApplicationsDirectory` ist auf Linux `/usr`; VST3-Suchpfade sind dort
  `/usr/lib/vst3` und `/usr/local/lib/vst3`, Nutzerordner `~/.vst3`, `~/.clap`,
  `~/.local/share/vst3`, `~/.local/share/clap`.
- Eine Plugin-`.so` braucht zum Linken kein X11 (JUCE 8 öffnet es spät), aber pluginval mit
  Editorprüfungen braucht einen Bildschirm (`xvfb-run` in der CI).
- Ein `0`-Byte-`.so` im Buildordner heißt: Linker noch am Arbeiten oder vom Speicherdruck
  umgebracht. Paketprüfung meldet das zu Recht. Dieselbe Ursache, anderes Symptom: eine
  halb geschriebene `.so` lädt, und pluginval meldet "No types found" — erst der Lauf nach
  dem Ende von `ninja` sagt etwas über das Plugin.

## Neuer Anfang: was zuerst lesen, welche Befehle dann

1. Diese Datei, dann `docs/linux-deploy-analyse.md` (Messwerte und Begründungen).
2. `git log --oneline -12`, `git status --short` — die Commits bis `b6cf0db` sind Sitzung 1,
   `bbe1260` (Zustandsfix), `4735107` und `77e0177` (Notizen), `cb74dd9` (Prüflauf und der
   kaputte CI-pluginval-Schritt) und `917da4c` (Installierer für alle Module) sind Sitzung 2.
3. Prüfen, ob `/tmp/psprobe` noch da ist (`ls /tmp/psprobe`). Wenn nicht: Abschnitt
   „Buildumgebung“ von oben. `build-linux/` (1,2 GB) und `dist/` (987 MB) sind
   gitignore-abgedeckt und überleben, solange nicht gelöscht wird.
4. Erste Aufgabe ist Aufgabe 1 oben (Warnungen). Der CLAP-Zustand ist entschieden; alle zwanzig
   Wirte-Prüfungen sind gelaufen und grün. Wer den Zustand nachprüfen will: `ninja ProbeTool`
   und die `clap-validator`-Zeilen oben.
