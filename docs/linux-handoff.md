# Linux-Umsetzung: Arbeitsstand und Restarbeit

Stand: 26.11., Sitzung 1. Diese Datei ist der Übergabe-Zustand für eine neue Sitzung.
Die Messwerte selbst stehen in `docs/linux-deploy-analyse.md` (197 Zeilen, mitgecommittet).

## Kurzfassung

Linux läuft. Kein CMake-Wechsel, keine Ports in `src/` außer einer Stelle. Alles gebaut:
20 VST3, 20 CLAP, Standalone, Connector-Helfer. Alle Tests grün, pluginval grün,
clap-validator bei 19 von 20 Plugins komplett grün. Verbleibende Arbeit: ein einziger
CLAP-Parameter der Suite, der einen Zustand nicht exakt überlebt, Warnungen aufräumen,
und Verpackungsformen für Verwaltungen (`.deb`, AppImage).

## Repo-Zustand

Vier neue Commits auf `main`, Arbeitsbereich sauber, **nichts gepusht**. `origin` ist
`https://github.com/Kujar3/PureSheen-Dynamics.git`, das Repo gehört nicht uns.

    04398dc Linux: what the port costs, with the numbers measured today
            docs/linux-deploy-analyse.md                    +197
    add3460 Linux: CI builds, tests, packages and uploads the plugins
            .github/workflows/linux.yml                     +196
    2b5f568 Linux: packaging and installing a complete build
            scripts/package-linux.sh                         +88
            scripts/install-plugin.sh                       +156
            installer/Linux-How-to-install.txt               +82
    51a37b4 Linux: the connector helper looks next to the settings file, and in /usr/local/bin
            src/plugin/Bridge.cpp                            +15 -1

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
| `tools/bridge/test_bridge.py` | 696 bestanden |
| `PureSheenDev bridgetest` / `importtest` | 128 bestanden / alle bestanden |
| pluginval, Strenge 10, Suite | SUCCESS, 25 Prüfgruppen (Editor über X11) |
| clap-validator, alle 20 CLAPs, `--in-process` | 19 komplett fehlerfrei, Suite: 3 FAILED, ein Parameter |
| Paket | `dist/PureSheen-Complete-1.3.0-Linux.tar.xz`, 240 MB, 111 Einträge, 43 s |
| Installierer | aus `build-linux` und aus dem Paketlayout, `--only vst3`, `--only clap`, Update-Lauf, `--system` ohne Root bricht korrekt ab |

## Buildumgebung: so sieht sie hier aus

Alte Sitzungs-Installation ist **nicht** sauber vorbereitet (kein `-dev`-Paketstand, kein
sudo). Deshalb liegt alles unter `/tmp/psprobe` — und `/tmp` ist flüchtig. Nach einem
Neustart von vorn:

    mkdir -p /tmp/psprobe && cd /tmp/psprobe
    git clone --depth 1 --branch 8.0.16-security https://github.com/JUCE-Dev/JUCE.git JUCE
    # fehlende Entwicklungsdateien ohne root besorgen und auspacken:
    apt-get download libasound2-dev libfreetype-dev libfontconfig-dev libx11-dev libxext-dev \
      libxrender-dev libxrandr-dev libxinerama-dev libxcursor-dev libgl-dev x11proto-dev
    for f in *.deb; do dpkg-deb -x "$f" prefix; done
    # mit root ginge einfacher:
    # sudo apt install libasound2-dev libfreetype-dev libfontconfig-dev libx11-dev libxext-dev \
    #   libxrender-dev libxrandr-dev libxinerama-dev libxcursor-dev libgl-dev x11proto-dev

    cmake -G Ninja -S . -B build-linux -DCMAKE_BUILD_TYPE=Release -DPURESHEEN_CLAP=ON \
      -DJUCE_PATH=/tmp/psprobe/JUCE \
      -DCMAKE_C_FLAGS="-I/tmp/psprobe/prefix/usr/include -I/tmp/psprobe/prefix/usr/include/x86_64-linux-gnu" \
      -DCMAKE_CXX_FLAGS="-I/tmp/psprobe/prefix/usr/include -I/tmp/psprobe/prefix/usr/include/x86_64-linux-gnu"
    # Linkerpfad braucht die extrahierten Bibliotheken:
    LIBRARY_PATH=/tmp/psprobe/prefix/usr/lib/x86_64-linux-gnu ninja -C build-linux -j 6 PureSheenSingles

Wichtig: `-j 6` statt `-j 24`. Ein anderer Prozess (ein LLM mit 55 GB) belegt den Rechner;
bei voller Parallelität bleiben ~2 GB übrig und LTO-Links bringen 0-Byte-Ausgaben oder
abgebrochene Builds. Die LTO-Warnung `using serial compilation of 128 LTRANS jobs` ist
normal, aber teuer an Speicher; `PURESHEEN_LINK_JOBS=2` in der CI ist die Antwort dort.

CLAP braucht den Pin und den Patch (beides eingecheckt bzw. im Repo):

    third_party/clap-juce-extensions  bei 7adee3a1bd4684d4caa5601100e364abccff4b4d, clap 1.2.7
    git -C third_party/clap-juce-extensions apply ../scripts/clap-juce-extensions-state-rescan.patch

Hilfsmittel, die in `/tmp/psprobe` liegen (ebenfalls neu zu holen):

    /tmp/psprobe/clapval/clap-validator     v0.4.1-127-g152b982 (ubuntu-22.04-Freigabe)
    /tmp/psprobe/pluginval/                 pluginval für Linux
    Logblätter: vst3-build.log, tools-build.log, clap-build.log, pluginval.log,
                singles-build.log, singles-build2.log, clone.log

## Nachbau der Prüfungen

    cd build-linux && ./CoreTests
    ./PureSheenDev_artefacts/Release/PureSheenDev selftest
    ./PureSheenDev_artefacts/Release/PureSheenDev bridgetest
    python3 ../tools/bridge/test_bridge.py
    /tmp/psprobe/pluginval/run-pluginval.sh   # oder PluginVal, Strenge 10, gegen die Suite
    xvfb-run -a ./PluginVal -v 10 -s 10 "build-linux/PureSheen_artefacts/Release/VST3/PureSheen Dynamics.vst3"
    # clap-validator, alle 20, über die Produktliste:
    while IFS=, read -r id name _; do [ -n "$id" ] || continue
      if [ "$id" = suite ]; then t=PureSheen; else t="PureSheen_$id"; fi
      /tmp/psprobe/clapval/clap-validator validate --in-process \
        "build-linux/${t}_artefacts/Release/CLAP/$name.clap" 2>&1 | grep "tests run"
    done < <(tail -n +2 installer/products.csv)

    bash scripts/package-linux.sh build-linux dist     # -> dist/PureSheen-Complete-1.3.0-Linux.tar.xz
    bash scripts/install-plugin.sh                     # oder --from dist/PureSheen-Complete-<version>-Linux
    # Probefahrt ohne den echten Rechner anzufassen:
    HOME=/tmp/fakehome bash scripts/install-plugin.sh --from <ordner>

## Noch zu tun, in sinnvoller Reihenfolge

1. **Der eine CLAP-Fehler in der Suite.** clap-validator meldet beim Zustandsvergleich
   nur diesen Parameter, in drei Prüfungen (`state-reproducibility-basic`, `-byte-exact`,
   `-buffered`):

       Match EQ Low Cutoff (B)  (meq.b.lo, clap id 3711867268)  20.00 (0.0000) vs 20.04 (0.0734)

   Das Einmodul-`PureSheen Match EQ` besteht dieselben Prüfungen, alle internen
   Rundlauf-Tests sind grün. Zwei Verdächtige, bisher nicht entschieden:
   - `orderRegion (s.lowHz, s.highHz, 20.0f, 20000.0f, 2^(1/6))` in
     `src/dsp/ParamTable.cpp:1220-1232`, beim Laden aufgerufen in `readMatchEqParams`
     (Zeile 1574). Eine Regel, die beim Speichern schon galt und beim zweiten Anwenden
     weiterschiebt, macht Zustände nicht exakt reproduzierbar. Die Zahl 20.04 passt nicht
     exakt zu diesem Zweig (sichtbarer Zweig ergibt 22.45 oder 17817, nicht 20.04).
   - Indexabbildung im CLAP-Wrapper der Suite (`third_party/clap-juce-extensions`,
     `src/wrapper/clap-juce-wrapper.cpp`): liest der Wrapper für diese ID einen Nachbarn,
     erscheint genau ein einzelner, knapp falscher Wert.

   Entscheidungstest: Suite-Zustand mit `meq.a.lo = 1000` und `meq.b.lo = 5000` speichern,
   neu laden, beide Werte vergleichen. Über die Bridge (`tools/bridge/`) oder über einen
   CoreTest, der die Suite als `AudioProcessor` erzeugt und `getStateInformation` /
   `setStateInformation` durchspielt — die vorhandenen Rundlauftests machen das für
   Einzelmodule schon.
2. **Warnungen vor `-Werror`.** 560 Stellen, davon 389 `-Wfloat-equal`, dazu
   `-Woverloaded-virtual` (auch in `src/plugin/Bridge.cpp` bei `getParameter`),
   `-Wswitch-enum`, `-Wsign-conversion`. CI läuft bewusst ohne `-Werror`.
3. **pluginval für alle 20 VST3.** Lokal nur die Suite gelaufen; der Workflow lässt alle
   laufen (Bericht, nicht Gate). Nach dem ersten CI-Lauf die Berichte ansehen.
4. **Windows/macOS gegenprüfen.** Die Codeänderung steckt in `#if JUCE_LINUX`, der
   Workflow ändert an bestehenden Jobs nichts. Ein Lauf der bestehenden Workflows nach dem
   Merge genügt als Sicherheit.
5. **Verpackungsformen.** `.deb` (oder AppImage/Flatpak) für Rechnerpflege; die
   jetzige Grundlage (Streuordner + `install-plugin.sh`) funktioniert ohne sie.
6. **Optionen, nicht angefangen:** LV2/LADSPA, natives ARM64, eine Seite
   `docs/linux-support.md` im Repo (die gibt es nicht; die Anleitung für Anwendende ist
   `installer/Linux-How-to-install.txt` im Paket, englisch wie die macOS-Version).

## Fallstricke, die schon Geld gekostet haben

- `readelf -h` schreibt die Feldnamen in der aktuellen Locale; auf einem deutschen System
  „Maschine:“. Jede Prüfung, die nach `Machine:` greppt, braucht `LC_ALL=C`. Sonst fällt
  sie still durch.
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
  umgebracht. Paketprüfung meldet das zu Recht.

## Neuer Anfang: was zuerst lesen, welche Befehle dann

1. Diese Datei, dann `docs/linux-deploy-analyse.md` (Messwerte und Begründungen).
2. `git log --oneline -6`, `git status --short` — die vier Commits sind der ganze Stand.
3. Prüfen, ob `/tmp/psprobe` noch da ist (`ls /tmp/psprobe`). Wenn nicht: Abschnitt
   „Buildumgebung“ von oben. `build-linux/` (1,2 GB) und `dist/` (987 MB) sind
   gitignore-abgedeckt und überleben, solange nicht gelöscht wird.
4. Erste Aufgabe ist Aufgabe 1 oben: der `meq.b.lo`-Nachweis. Ein Testschritt, der
   A und B klar unterschiedliche Werte speichert und lädt, entscheidet zwischen
   Lade-Kopplung und Wrapper-Abbildung.
