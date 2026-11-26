# PureSheen Dynamics als Linux-VST3 deployen – Analyse (26.11., lokale Erprobung)

Umgebung der Erprobung: Ubuntu 24.04 (x86_64), GCC 13.3, CMake 3.28, Ninja 1.11,
JUCE 8.0.16-security (Checkout in /tmp/psprobe/JUCE), clap-juce-extensions Commit
7adee3a1bd4684d4caa5601100e364abccff4b4d + clap 1.2.7 (Pin aus der macOS-CI), eigener
Patch scripts/clap-juce-extensions-state-rescan.patch angewandt.
Kein Quelltext geändert, keine CMakeLists.txt geändert – der Bestand des Repos ist
unangetastet (die neue Analysedatei ausgenommen).

## Kurzfazit

**Ja – der Aufwand ist klein.** Alle Linux-Formate bauen aus dem vorhandenen Stand
heraus, und alle vorhandenen Tests bestehen.

## Empirische Belege (heute auf diesem Rechner ausgeführt)

| Schritt | Ergebnis |
|---|---|
| `cmake -S . -B build-linux` (JUCE aus /tmp) | Configure in 14 s ok |
| `CoreTests` | **709 Testfälle, 0 failed** (5:55 min) |
| `PureSheenDev selftest` | **386 passed / 0 failed**, `producttest` **1147 passed**, inkl. „keine Allokation im processBlock“ (3:20 min) |
| `PureSheenDev bridgetest` / `importtest` | 128 passed / all passed |
| `tools/bridge/test_bridge.py` (Linux-Binaries) | **696 passed, 0 failed** |
| `pluginval --strictness-level 10` (Linux-Build) | **SUCCESS**, 25 Testgruppen – Editor-Tests liefen mit (X11 auf :10) |
| CLAP via clap-juce-extensions | gebaut; `clap-validator`: 29 passed, **3 failed** – siehe unten |
| Artefakte | `PureSheen Dynamics.so` 19,5 MB, `.clap` 19,4 MB, Standalone-ELF 13,3 MB, zusätzlich Single-Plugin Tape (VST3 + CLAP) |

Build-Zeiten auf 24 Kernen: kompletter JUCE-Modul-Scan + VST3-Link ca. **10 min**,
4 weitere Targets ca. 9 min. Gesamtes Set (Suite + 19 Singles) grob 45–90 min.

## Der einzige echte Build-Blocker (fehlende -dev-Pakete, kein Codeproblem)

    X11/extensions/Xrandr.h: Datei oder Verzeichnis nicht gefunden   (beim Bauen von juceaide)

Behoben mit

    sudo apt install libasound2-dev libfreetype-dev libfontconfig-dev libx11-dev libxext-dev \
                     libxrender-dev libxrandr-dev libxinerama-dev libxcursor-dev libgl-dev x11proto-dev

(Ohne sudo ging es auch: die betreffenden Debs nach ein lokales Prefix entpackt und
CFLAGS / LIBRARY_PATH / LDFLAGS darauf gezeigt – ein normaler apt-Aufruf genügt aber.)

Positiv aufgefallen: die Plugin-.so hat **keine X11-Abhängigkeit** (`ldd`: nur
freetype/fontconfig/expat/png/brotli/libstdc++/libm/libc) – JUCE 8 dlopent X11 erst zur
Laufzeit. Headless-Scan und CI-Validierung ohne Display sind damit unkritisch, und
JUCE_WEB_BROWSER=0 / JUCE_USE_CURL=0 halten webkit/gtk komplett draußen.

## Was trotzdem zu tun ist (Aufwand geschätzt)

1. **CMake: 0 Zeilen.** `juce_add_plugin` liefert unter Linux automatisch VST3, CLAP und
   Standalone; Audio Units sind bereits über `if(APPLE)` gekapselt. Alle SSE-Intrinsics
   sind sauber gewrappt (`#if defined(__SSE__) / __SSE2__` -> `PS_QUAD_SSE2`), GCC
   definiert sie auf x86-64 per Default.
2. **Code: 1 kleine Stelle – Claude-Bridge.** `src/plugin/Bridge.cpp:387 findHelper()`
   nutzt `globalApplicationsDirectory`, der ist unter Linux `/usr`, gesucht wird also
   `/usr/PureSheen Dynamics/PureSheenBridge`. Linux-Zweig nötig (ca. 5 Zeilen, z. B.
   `/usr/local/bin` und `~/.local/share/PureSheen Dynamics`), plus Doku
   (`installer/*-How-to-install.txt` analog).
3. **Packaging: ca. 40 Zeilen Script.** `scripts/package-linux.sh` nach Vorbild
   `scripts/package-mac.sh` (die lipo/ditto-Universal-Checks entfallen). Größer ist die
   **Entscheidung**, nicht die Arbeit: Inno Setup gibt es nicht -> `.tar.xz` als
   einfachste Parallele zum manuellen Zip, zusätzlich evtl. `.deb` / AppImage / Flatpak.
4. **Install-Skript: ca. 40 Zeilen bash** statt `scripts/install-plugin.ps1`.
   Host-Suchpfade: `~/.vst3` (ohne root), `/usr/local/lib/vst3` bzw. `/usr/lib/lxvst`;
   CLAP nach `~/.clap` bzw. `/usr/local/lib/clap`.
5. **CI: 1 Workflow.** `.github/workflows/linux.yml` als Kopie von `macos.yml`, ohne
   AU/`auval`, dafür `pluginval` (offizieller Linux-Release, v1.0.4) und
   `clap-validator` (ubuntu-Build). Etwa 120 Zeilen.
6. **LTO unter GCC:** `lto-wrapper: using serial compilation of 128 LTRANS jobs` –
   speicherhungrig (auf diesem voll belegten Rechner knapp). `PURESHEEN_LINK_JOBS=1–2`,
   ggf. `-flto=auto` / Linker-Feintuning.
7. **Warnungen:** GCC erzeugt ca. 560 Meldungen (389 x `-Wfloat-equal`, dazu
   `-Woverloaded-virtual`, `-Wswitch-enum`, `-Wsign-conversion`). Harmlos, aber für
   `-Werror` im CI vorher bereinigen.
8. **Nicht Linux-spezifisch, aber jetzt sichtbar:** `clap-validator` meldet 3
   fehlgeschlagene State-Reproducibility-Tests, alle mit derselben Ursache:
   `Match EQ Low Cutoff (B) 20.00 vs 20.04` nach State-Roundtrip
   (`state-reproducibility-basic`, `-byte-exact`, `-buffered`). Das ist ein
   Param-Roundtrip-Problem in Match EQ und läuft auf Windows/macOS vermutlich genauso
   (die Mac-CI führt keinen clap-validator aus) -> vor einem Linux-Release auf Windows
   gegenprüfen.
9. **Lizenz:** Projekt AGPL-3.0, JUCE 8 dual AGPLv3/commercial – passt und ist
   plattformneutral. Die macOS-Signatur/Notarisierung und der
   „Plugin ist nicht vertrauenswürdig“-Hinweis entfallen.
10. **Nicht enthalten / später:** LV2/LADSPA (Ardour-Publikum will das oft – JUCE erzeugt
    kein LV2, das wäre ein eigenes Projekt) und nativer ARM64-Support: die
    Nicht-SSE-Pfade existieren, sind aber **nie getestet** -> eigener aarch64-Testlauf.
    Wayland nur über XWayland (JUCE 8 ist X11).

## Spuren der Erprobung

- `build-linux/` (444 MB, gitignored) mit allen Linux-Artefakten:
  - `PureSheen_artefacts/Release/VST3/PureSheen Dynamics.vst3/Contents/x86_64-linux/PureSheen Dynamics.so`
  - `PureSheen_artefacts/Release/CLAP/PureSheen Dynamics.clap`
  - `PureSheen_artefacts/Release/Standalone/PureSheen Dynamics`
  - `PureSheen_tape_artefacts/Release/{VST3,CLAP}/...`
  - `CoreTests`, `PureSheenDev_artefacts/Release/PureSheenDev`,
    `PureSheenBridge_artefacts/Release/PureSheenBridge`
- Logs und Fremdwerkzeug unter `/tmp/psprobe/` (JUCE-Checkout, pluginval, clap-validator,
  entpackte Header-Pakete): `/tmp/psprobe/{vst3-build,tools-build,clap-build,pluginval,clapval}.log`
- `third_party/clap-juce-extensions` ausgecheckt (Pin 7adee3a1, Patch angewandt).
  JUCE regulär holen mit:
  `git clone --depth 1 --branch 8.0.16-security https://github.com/juce-framework/JUCE.git third_party/JUCE`

## Reproduktion der Erprobung

    # 1) Zusatzpakete (siehe oben), dann JUCE + clap-juce-extensions holen wie in der macOS-CI
    # 2) Configure
    cmake -S . -B build-linux -G Ninja -DCMAKE_BUILD_TYPE=Release
    # 3) Tests
    cmake --build build-linux --target CoreTests PureSheenDev PureSheenBridge -j 8
    ./build-linux/CoreTests
    ./build-linux/PureSheenDev_artefacts/Release/PureSheenDev selftest
    python3 tools/bridge/test_bridge.py \
      build-linux/PureSheenBridge_artefacts/Release/PureSheenBridge \
      build-linux/PureSheenDev_artefacts/Release/PureSheenDev
    # 4) Plugins
    cmake --build build-linux --target PureSheen_VST3 PureSheen_CLAP PureSheen_Standalone PureSheenSingles
    # 5) Validierung
    pluginval --strictness-level 10 --validate "build-linux/PureSheen_artefacts/Release/VST3/PureSheen Dynamics.vst3"
    clap-validator validate "build-linux/PureSheen_artefacts/Release/CLAP/PureSheen Dynamics.clap"

## Vorgesehene nächste Schritte (noch nicht erledigt)

1. `scripts/package-linux.sh`
2. `scripts/install-plugin.sh`
3. `.github/workflows/linux.yml`
4. Bridge-`findHelper()`-Linux-Zweig + Doku
5. Fix-Kandidaten für den Match-EQ-Param-Roundtrip suchen

## Umsetzung der nächsten Schritte (gleicher Stand)

Alles Folgende ist gebaut und getestet, nicht nur geplant.

**Codeänderung (bleibt bei einer Stelle):** `src/plugin/Bridge.cpp`, `findHelper()` hat jetzt
einen `#if JUCE_LINUX`-Zweig (`/usr/local/bin/PureSheenBridge`, dann der Ordner neben der
Registrierungsdatei). Kompiliert mit den exakten Build-Flags, 1 vorhandene Warnung.

**Neue Dateien:**

| Datei | Zweck |
|---|---|
| `scripts/package-linux.sh` | Pendant zu `package-mac.sh`; erzeugt `dist/PureSheen-Complete-<version>-Linux.tar.xz` |
| `scripts/install-plugin.sh` | Pendant zu `install-plugin.ps1`; eine Kopie nach `~/.local/share/PureSheen-Dynamics`, Symlinks in allen Scanordnern; `--system`, `--from`, `--dest-root`, `--only vst3|clap` |
| `installer/Linux-How-to-install.txt` | liegt im Paket (deutsches Gegenstück fehlt bewusst, siehe macOS-Datei) |
| `.github/workflows/linux.yml` | Ubuntu-Build mit allen Tests, Pluginbau, Validierern, Artifact-Hochladen |

**Build:** `ninja PureSheenSingles` = 33/33 Ziele, 0 Fehler, 0 `error:` im Log. Ergebnis:
20 VST3, 20 CLAP, Standalone, Bridge. Die 560 Warnungen bleiben (389 × `-Wfloat-equal`).

**Paket:** 758 MB Streuordner, 111 Einträge, 240 MB `tar.xz` in 43 s. `xz` auf Stufe 6 wäre
12 Minuten unter laufender Last — das Skript nutzt `xz -T2 -3`, die Datei wird nur wenige MB
größer. Architekturprüfung braucht `LC_ALL=C readelf`: ohne englische Locale schreibt `readelf`
„Maschine:“, und die Prüfung wäre still durchgefallen (genau so ist sie zuerst
verstummt mit Code 1 abgesprungen; zweiter Fall: eine Zuweisung `m="$(readelf … | sed …)"`
beendet `set -euo pipefail` das Skript, wenn `readelf` fehlschlägt — noch bevor die
Fehlermeldung ausgegeben wird — deshalb jetzt `|| true` an der Zuweisung).

**Installation getestet** (mit `HOME` in einen leeren Ordner, also ohne den echten Rechner
anzufassen): aus `build-linux`, aus dem Paketordner, relativ und absolut, `--only vst3`,
`--only clap`, erneutes Installieren als Update (die Symlinks zeigen auf die eine Kopie,
der Inhalt wandert mit), `--system` ohne Root bricht mit dem richtigen sudo-Befehl ab.

**clap-validator, alle 20 CLAPs, `--in-process`:** 19 von 20 vollständig fehlerfrei
(44 Prüfungen, 32 bestanden, 1 Warnung, 11 übersprungen; die Warnung heißt nur „hat zufällige
Bytes geladen ohne abzustürzen“). Die Suite zeigt 3 Fehler, alle derselbe Parameter:

    Match EQ Low Cutoff (B)  (meq.b.lo, clap id 3711867268)  20.00 (0.0000) -> 20.04 (0.0734)

Das Einmodul-`PureSheen Match EQ` besteht dieselben drei Prüfungen, und die internen
Rundlauf-Tests (709 CoreTests, 1147 Producttests, 128 Bridgetests) sind alle grün. Der
Falls tritt also nur in der Suite und nur über die CLAP-Seite auf. Zwei Verdächtige,
nicht entschieden:

1. Beim Laden läuft `orderRegion (s.lowHz, s.highHz, 20.0f, 20000.0f, 2^(1/6))`
   (`ParamTable.cpp:1220`, aufgerufen in `readMatchEqParams` bei 1574) noch einmal über die
   gelesenen Werte. Eine Regel, die beim Speichern schon galt, beim zweiten Anwenden aber
   weiterschiebt, macht den Zustand nicht exakt reproduzierbar. Die sichtbaren Zahlen
   (20.04) passen aber nicht exakt zu diesem Zweig.
2. Die CLAP-Abbildung Parameter-Index -> JUCE-Parameter in der Suite: liest der Wrapper für
   diese ID einen Nachbarn, erscheint genau solch ein einzelner, knapp falscher Wert.

Beides wäre mit einem gezielten Test entscheidbar (Suite-Zustand mit meq.a.lo = 1000 und
meq.b.lo = 5000 speichern, laden, beide Werte vergleichen). Nach der Ursache zu urteilen nicht
Linux-spezifisch; auf Windows und macOS dasselbe zu erwarten, dort aber nicht geprüft.

**pluginval:** Suite bei Strenge 10 mit SUCCESS (25 Prüfgruppen, Editorprüfungen über X11);
die CI lässt jetzt alle 20 laufen.

## Bewusst noch offen

- `docs/linux-support.md` gibt es nicht (in `docs/` liegen nur diese Analyse und ein
  Bildschirmfoto). Für Anwendende ist die Anleitung jetzt `installer/Linux-How-to-install.txt`
  im Paket; eine kurze Seite für das Repository wäre noch schön.
- 560 Warnungen vor `-Werror` aufräumen.
- LV2/LV2-Smoke und natives ARM64.
- `.deb`/AppImage/Flatpak (Grundlage funktioniert ohne sie).
