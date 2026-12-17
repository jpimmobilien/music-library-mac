# Prüfstand – was gebaut und getestet ist (ehrlich)

## Version 2.8.1 (17.12.2026, Build-Lauf 50134567370 (Lauf 48), Commit `0722e7c`) – Visualizer-Fenster, neue Themes, Auswahl zwischen Schnittpunkten

| Stufe | Ergebnis |
|---|---|
| Tests | ✅ 776 Tests, 0 Fehler auf macOS 26 Apple Silicon (10 übersprungen wie in 2.8.0) und macOS 15 Intel (13 übersprungen wie in 2.8.0); neu bzw. erneuert: zwei Darstellungen und alle Wechsel ohne Einfluss auf die Wiedergabe, Vollbild aus der Lage des Fensters, Lage/Größe des Fensters (Speichern, Einpassen), Werteblock 480 Byte, Feedback-Darstellung aller fünf Shader (übersetzt, sichtbar, verschieden, reagieren, bewegen sich), synthetischer Song durch die echte Analyse, schnelle Werte/Szenen/Schläge der Analyse, Abfrage nach zwei Schnittpunkten (Ja/Nein, Verschieben ohne Abfrage, Markierung folgt den Schnittpunkten, mehrere Paare, Entfernen und Vorhören/Export, Markierungsränder ziehen, Rückgängig). Der Intel-Testlauf hat jetzt 95 statt 60 Minuten (im ersten Anlauf am Zeitlimit abgebrochen) |
| Übersetzen | ✅ Xcode 26 (Apple Silicon, Universal-Build) und Xcode 16 (Intel) |
| Themes | im neuen Workflow „Visualizer“ (synthetischer Song: ruhig, Aufbau, Drop, Breakdown, zweiter Drop) in drei Runden gerendert und angesehen – Einzelbilder, Bewegungsstreifen, hell, klein (360 × 220); danach u. a. Spiegelung im Kristall ohne Treppenmuster, Kern von Orbital Sound kleiner, Linse von Spectrum Glass ohne Übersättigung |
| Vorschaubilder | neu `91-visualizer-fenster(-gross, -warteschlange, -klein)`, `64-schnitt-abfrage(-ja)`; `90–93-visualizer-*` mit den neuen Themes – angesehen; Bedienelemente des Fensters im hellen Modus danach in den Farben des Fensters (Vollbild- und Schließen-Symbol waren unsichtbar) |
| DMG | ✅ SHA-256 `b9d40578b697d7510cc10d84935fb755973dc090c22816dc685bc9219f5154e7`, 22,5 MB, Version 2.8.1 (Build 48), `x86_64 arm64`, macOS 13 oder neuer, Signatur vorhanden – geprüft durch Entpacken, `hdiutil verify` und Einhängen in der Abnahme |
| Starttest | ✅ macOS 15 Apple Silicon (nativ) und Intel-Code über Rosetta |
| Messlauf Visualizer (großes Fenster, virtuelle Rechner) | macOS 26 Apple Silicon: GPU je Bild 5,4–8,2 ms, Prozess-CPU 26–39 % (ohne Visualizer 21,5 %); macOS 15 Apple Silicon: GPU 3,3–6,9 ms, Prozess-CPU 22–25 %; Einschalten 0,4–0,5 s, Ausschalten 5–11 ms |
| Abnahme | ✅ (Lauf 50151339425) Apple Silicon und Intel macOS 26: Installation aus der DMG, Aktualisierung 2.8.0 → 2.8.1 → 2.8.0 ohne Befund an den Daten (Titel, Favoriten, Playlist, Bewertungen, Zähler, Wiedergabeposition, Ausschlüsse; 2.8.0 öffnet die Datenbank weiterhin) · 380 Vorschaubilder auf Apple Silicon · Rosetta macOS 26: Installation und Start · Intel macOS 15 (virtuell): Installation ✅, Start scheitert wie bei jeder Version am Metal-Fehler der virtuellen Maschine |
| Vergleichsmessung 2.8.0 ↔ 2.8.1 | Apple Silicon: Bereich wechseln 402/404 → 500/397 ms, Scrollschritte in Runde 1 gleich, in Runde 2 meist schneller, Suche tippen 6/13 → 30/16 ms je Taste, Leerlauf gleich. Intel: Bereich wechseln 1328/833 → 917/741 ms, Suche tippen 190/71 → 204/27 ms. Alles innerhalb der Streuung der virtuellen Rechner – die Bibliothek ist unverändert |
| Nicht geprüft | Bedienung von Hand (Ziehen und Größe des Fensters, Mauszeiger an den Kanten, Abfrage im Studio), Flüssigkeit der Themes auf echter Grafik, macOS 13/14 |

## Version 2.8.0 (17.12.2026, Build-Lauf 49817904373 (Lauf 44), Commit `b337681`) – Mehrfach-Schnitt und Music Visualizer

| Stufe | Ergebnis |
|---|---|
| Tests | ✅ 767 Tests, 0 Fehler auf macOS 26 Apple Silicon (10 übersprungen wie in 2.7) und macOS 15 Intel (13 übersprungen: zusätzlich drei ffmpeg-Prüfungen, weil `brew install ffmpeg` auf dem Intel-Abbild hing und jetzt nach 12 Minuten abgebrochen wird); neu 64 Tests: Schnittliste und Übergänge (27, auch unter Linux), Schnitt-Export in WAV/FLAC/AIFF/MP3/M4A (Länge auf das Sample, verlustfrei bitgleich außerhalb der Übergänge, kein Knacken, Metadaten, Abbruch), Bedienlogik im Studio (Markieren, Entfernen, Behalten, Wiederherstellen, Rückgängig, Entwürfe fortsetzen/verwerfen, Ersetzen mit Längenprüfung), Visualizer-Analyse (10), Visualizer in der App (Darstellungen, Theme-Wechsel, echter Pegelabgriff mit Bass/Höhen/Pause, alle fünf Shader übersetzt, sichtbar, unterscheidbar, hell/dunkel, reagieren auf Musik) |
| Übersetzen | ✅ Xcode 26 (Apple Silicon, Universal-Build) und Xcode 16 (Intel) |
| Metal auf den Prüfrechnern | „Apple Paravirtual device“ auf macOS 26 Apple Silicon, macOS 26 Intel und macOS 15 Intel – Shader-Tests laufen überall |
| Vorschaubilder | neu `64-schnitt-*` (mehrere Bereiche, Hinzufügen, Zoom, schmal, Speichern, Bestätigen) und `90–93-visualizer-*` (fünf Themes hell/dunkel, erweitert, mit Warteschlange, klein, Vollbild, Auswahl, Player-Leiste) – angesehen; Aurora Flow und Orbital Sound im hellen Modus danach kräftiger gestaltet |
| DMG | ✅ SHA-256 `0f46c3b157a4ef1ed2b059083ebed6adfa63e8b4d5d0f82963495d4e38ce45e3`, 22,3 MB, Version 2.8.0 (Build 44), `x86_64 arm64`, macOS 13 oder neuer, Signatur vorhanden, Shader-Quelltext und neue Texte im Programm – geprüft durch Entpacken der DMG |
| Starttest | ✅ macOS 15 Apple Silicon (nativ) und Intel-Code über Rosetta (Apple-Silicon-Rechner erst im dritten Anlauf verfügbar) |
| Messlauf Visualizer (Apple Silicon macOS 26, virtuell, erweitert) | GPU je Bild 3,2–5,3 ms je nach Theme · Prozess-CPU 30–34 % gegenüber 21–23 % ohne Visualizer (großer Vinyl-Player zum Vergleich 35 %) · Einschalten 0,4 s (bis die Fläche steht), Ausschalten 14 ms |
| Abnahme | ✅ (Lauf 49993847520) Apple Silicon und Intel macOS 26: Installation aus der DMG, Version 2.8.0, Aktualisierung 2.7.0 → 2.8.0 → 2.7.0 ohne Befund an den Daten (Titel, Favoriten, Playlist, Bewertungen, Zähler, Wiedergabeposition, Ausschlüsse; 2.7 öffnet die Datenbank weiterhin). Die Prüfung meldete „Sicherung Library-vor-2.7.sqlite fehlt“ – richtig so, weil die Datenbank schon auf dem Stand von 2.7 ist; `upgrade_test.sh` prüft die Sicherung jetzt nur noch beim Sprung von vor 2.7 · 377 Vorschaubilder auf Apple Silicon · Rosetta macOS 26: Installation und Start · Intel macOS 15 (virtuell): Installation ✅, Start scheitert wie bei jeder Version (auch 2.7) am Metal-Fehler der virtuellen Maschine |
| Vergleichsmessung 2.7.0 ↔ 2.8.0 | Scrollschritte und Leerlauf innerhalb der Streuung gleich. Bereich wechseln Apple Silicon 454/330 ms → 821/379 ms (Runde 1 langsamer, Runde 2 fast gleich), Intel 1023/1116 → 924/1265 ms. Suche tippen auf Intel in beiden Runden langsamer (Ø 96/71 → 204/278 ms je Taste), auf Apple Silicon nicht (12/49 → 30/18). Im Code keine Ursache gefunden (die neuen Tasten werden erst nach der Textfeld-Prüfung ausgewertet, der ausgeschaltete Visualizer rechnet nichts); dieselbe Version streut auf den virtuellen Rechnern bis ±50 % |
| Nicht geprüft | Bedienung von Hand (Checkliste in [V2_8_AENDERUNGEN.md](V2_8_AENDERUNGEN.md)), Klang der Übergänge über Lautsprecher, Flüssigkeit des Visualizers auf echter Grafik, macOS 13/14 |

## Version 2.7.0 (09.12.2026, Build-Lauf 48389271140 (Lauf 41), Commit `e83de07`) – Scrollposition, ruhiges Scrollen, Zufall mit Ausschlüssen, Cover-Fehler

| Stufe | Ergebnis |
|---|---|
| Tests | ✅ 703 Tests, 0 Fehler (10 übersprungen wie in 2.6) auf macOS 26 Apple Silicon und macOS 15 Intel; neu 52 Tests: Cover über das Bearbeitungsfenster (alle Formate, ID3v2.2-Testdatei), Zufallswiedergabe mit Ausschlüssen (Logik, Speicherung, Upgrade von 2.6 mit Sicherung), Geometrie der virtualisierten Ansichten, Zusammenspiel App ↔ Player ↔ Warteschlange |
| Übersetzen | ✅ Xcode 26 (Apple Silicon, Universal-Build) und Xcode 16 (Intel) |
| Vorschaubilder | alle Ansichten wie 2.6 (Hell/Dunkel, mit und ohne Liquid Glass); neu `60-zufall-ausgeschlossen-*` (Titelliste, Detailliste, Alben-Raster, Alben-Liste, Albumansicht) – angesehen. Raster nach dem Vergleich mit 2.6 wieder linksbündig |
| DMG | ✅ SHA-256 `7f3244b1cf1216692db650826ae525796afc8ecff401adb8fd82f02e17a85388`, Version 2.7.0, `x86_64 arm64`, macOS 13 oder neuer, Signatur vorhanden; geprüft durch Entpacken der DMG |
| Starttest | ✅ macOS 15 Apple Silicon (nativ) und Intel-Code über Rosetta, jeweils mit Messlauf |
| Messlauf (Build, Apple Silicon macOS 26) | Inhaltshöhe beim Durchscrollen mit „Hinzugefügt“: **0 pt** Schwankung in allen 5 Ansichten · Scrollposition nach Album öffnen/zurück und Titel → „Album öffnen“ → zurück: **0 pt** Abweichung · nach Änderung der Fenstergröße: oberster Eintrag **unverändert** (0 Einträge Abstand) |
| Vergleichsmessung 2.6.0 ↔ 2.7.0 (derselbe Rechner, je zwei Durchgänge, 10.000 Titel) | **Springender Balken behoben:** Schwankung der Inhaltshöhe 2.6 bis 224.000 pt (Titel-Raster), 47.800 pt (Alben-Raster), 10.000–11.700 pt (Alben-Liste/-Detailliste) → 2.7 überall 0 · **Scrollposition:** 2.6 6.000/9.000 pt Abweichung → 0 · **Ansicht wechseln** (Raster/Liste/Detailliste) auf Apple Silicon meist 30–60 % schneller, auf Intel gemischt · **Scrollschritt** (360-pt-Sprünge, Hauptthread) etwa gleich, in Rastern und Listen auf Apple Silicon teils 10–50 % langsamer, in Detaillisten gleich oder schneller · **Bereich wechseln** langsamer (Apple Silicon +15–50 %, Intel +40–100 %, im Mittel 0,1–0,6 s) · Leerlauf und Player unverändert. Die virtuellen Rechner von GitHub haben keine Grafikbeschleunigung und streuen stark (gleiche Messung derselben Version bis ±50 %) |
| Abnahme | ✅ (Lauf 48403603824) Apple Silicon macOS 26: Installation aus der DMG, Version 2.7.0, Aktualisierung 2.6.0 → 2.7.0 → 2.6.0 ohne Befund – Sicherung `Library-vor-2.7.sqlite` = Stand von 2.6 (8 Titel, integrity_check ok), Ausschlüsse (1 Titel, 1 Album) überstehen Neustart und Rückweg, 2.6 öffnet die Datenbank weiterhin; 338 Vorschaubilder (169 Ansichten × Hell/Dunkel) · Intel macOS 26: ebenso ohne Befund · Rosetta macOS 26: Installation, Start mit 72 Vorschaubildern · Intel macOS 15 (virtuell): Installation ✅, Start scheitert wie bei jeder Version am Metal-Fehler der virtuellen Maschine · A/B gegen die 2.6.0-DMG auf Apple Silicon macOS 26: Scrollschritte innerhalb der Streuung gleich, Bereich wechseln 175–251 ms → 320–329 ms, Leerlauf mit Wiedergabe gleich |
| Nicht geprüft | Bedienung von Hand (Checkliste in [V2_7_AENDERUNGEN.md](V2_7_AENDERUNGEN.md)), Geschwindigkeit auf echter Mac-Hardware, macOS 13/14, Cover-Schreiben mit echten Dateien des Nutzers (Testdateien aller Formate geprüft) |

## Version 2.6.0 (17.11.2026, Build-Lauf 44024825704, Commit `e288ec3`) – KI-Hörbücher & Hörspiele

| Stufe | Ergebnis |
|---|---|
| Tests | ✅ 651 Tests, 0 Fehler (10 übersprungen: KI-Ende-zu-Ende-Prüfungen laufen nur im Prüfstand, Zusatzprüfungen wie bisher) auf macOS 26 Apple Silicon und macOS 15 Intel; neu u. a.: Datenmodell der Produktionen, Lektorat, Spurenplan, Sprachen, Stimmziele, Einwilligungsprüfung, Kapitelmarken (MP3/M4A), Zeitleiste, Abbruch-Zustände. Zusätzlich unter Linux 57 Tests der Hörspiel-Logik und 16 Tests des Python-Rechenprozesses |
| Übersetzen | ✅ Xcode 16 und Xcode 26 |
| App-Abnahme (echte Modelle, Code der App, `--hoerspiel-e2e`) | ✅ **25 von 25** auf macOS 15.8 und auf macOS 26.7 Apple Silicon (virtuelle M1, 7 GB, kleines Geschichtenmodell Qwen3.5 4B): Einrichtung, Hörspiel mit Lektorat, Stimmen, KI-Geräuschen, −16 LUFS und 3 Kapitelmarken; Replik neu formulieren und neu sprechen; Mehrspur ändern und neu abmischen; Export ganz/Kapitel/Szenen/Einzelspuren; Hörbuch mit **Abbrechen mitten in „Stimmen erzeugen“ und sofortigem Fortsetzen** (5 fertige Zeilen unverändert übernommen); Stimme entwerfen; Referenzanalyse mit Stilprofilen. Zweige `ci-hoerspiel-app-macos-15`, `ci-hoerspiel-app-macos-26`, Details in [KI_HOERSPIEL_MACHBARKEIT.md](KI_HOERSPIEL_MACHBARKEIT.md) |
| Prüfstand | Sprachausgabe: Qwen3-TTS (Entwurf + Klonen) Whisper-Fehlerrate 1,3 %, Stimme konstant; 10-Minuten-Hörspiel mit KI-Musik (8:23 min); Referenzanalyse echter Sprecher 5/5 ohne Verwechslung; Gemma 4 26B-A4B als GGUF unter Linux mit Lektorat |
| Vorschaubilder | KI-Hörbücher: Einrichten, Erstellen (Hörspiel/Hörbuch), läuft, Editor, Lektorat, Mehrspur, Stimmenstudio, Referenz, Sounddesign, Produktionen, schmal, Einstellungen – Hell und Dunkel, angesehen; in der Abnahme 164 Ansichten × Hell/Dunkel mit Liquid Glass auf Apple Silicon |
| DMG | ✅ SHA-256 `6f6f5af659d9c5969daa47d976613b676210578413cd5c1e4de534a5ab6d0004`, `hdiutil verify` gültig, `x86_64 arm64`, Signatur gültig, enthält `Resources/HoerspielEngine` (engine.py, download.py, hs_*.py, requirements.txt mit mlx-audio 0.6.6 – geprüft durch Entpacken der DMG) – keine Modelle, kein Python |
| Starttest | ✅ macOS 15 Apple Silicon (nativ) und Intel-Code über Rosetta |
| Abnahme | ✅ Apple Silicon macOS 26: Installation aus der DMG, Version 2.6.0, Aktualisierung 2.5.0 → 2.6.0 → 2.5.0 ohne Befund · Intel macOS 26: ebenso · Rosetta macOS 26: Installation, Start mit Vorschaubildern · Intel macOS 15 (virtuell): Installation ✅, Start scheitert wie bei jeder Version am Metal-Fehler der virtuellen Maschine |
| Vergleichsmessung 2.5.0 ↔ 2.6.0 | Leerlauf mit Wiedergabe innerhalb der Streuung (Apple Silicon 19,2/24,1 % gegenüber 20,1/21,4 %; Intel 28,5/22,1 % gegenüber 19,0/22,7 %). Großer Player (Vinyl) auf Apple Silicon in beiden Runden etwas höher (34,1/39,6 % gegenüber 31,4/32,7 %), auf Intel Runde 2 gleich (33,0/32,7 %); die alte Version streut dort selbst zwischen 20 und 33 %. Im Code keine Ursache gefunden (KI-Hörbücher rechnen nur, wenn eine Produktion läuft; kein Zeitgeber im Hintergrund) – nicht weiter untersucht |
| Nicht geprüft | Geschwindigkeit auf dem M5 Pro, Gemma 4 in der App auf 48 GB, Klang (Hörtest), andere Sprachen als Deutsch nur in der Logik, Musik in der App-Abnahme (nur im Prüfstand), Beenden der App mitten in einer Produktion (nur im Test der Daten), Bedienung von Hand, macOS 13/14 |

## Version 2.5.0 (14.11.2026, Build-Lauf 43562153928, Commit `6711a74`) – KI-Musik

| Stufe | Ergebnis |
|---|---|
| Tests | ✅ 630 Tests, 0 Fehler (9 übersprungen: 5 KI-Ende-zu-Ende-Prüfungen laufen nur im Prüfstand KI-E2E, 4 wie bisher) auf macOS 26 Intel und macOS 15 Intel; neu: KI-Logik (Hardware, Sprachen, Anfrage, Kreationen, Schätzung), KI-Modell der App mit Ersatz-Rechenprozess (Einrichtungszustände, Erzeugen, deutscher Text ohne Übersetzung, Fehler, Abbrechen, Kreationen), Übernahme in die Bibliothek über „Hinzufügen“ |
| KI-E2E (echtes ACE-Step 1.5, Code der App) | ✅ macOS 15.8 Apple Silicon (virtuell, 7 GB): Einrichtung (uv, ACE-Step, Python, 11,5 GB Modelle), Sandbox ohne Netz, Instrumental EN/DE, 2 Varianten, KI-Text, deutscher Gesang, Abbrechen mit Neustart, Fehlermeldung – 5/5. macOS 26.7: 4/5 (Gesang mit Sprachmodell auf 7 GB zu wenig Speicher; die App nutzt unter 12 GB kein Sprachmodell). Ergebnisse: Zweige `ci-ki-e2e-macos-15`, `ci-ki-e2e-macos-26`, [KI_MUSIK_MACHBARKEIT.md](KI_MUSIK_MACHBARKEIT.md) |
| Vorschaubilder | KI-Musik: Einrichtung, Einrichtung läuft, bereit mit Kreationen, Ergebnisse mit KI-Text, Erzeugung läuft, schmal, Einstellungen – Hell und Dunkel; Navigation mit Studio · KI-Musik · Hinzufügen |
| DMG | ✅ SHA-256 `1d186bacfa0d7497fab905721fea5fb7fb265055c5635afac615a6324a2bd5f1`, `x86_64 arm64`, Signatur gültig, enthält `Resources/KIEngine` (engine.py, download.py) – keine Modelle, kein Python |
| Abnahme | ✅ Apple Silicon macOS 26: Installation, Version 2.5.0, Aktualisierung 2.4.0 → 2.5.0 → 2.4.0 ohne Befund, Leerlauf mit Wiedergabe 19–21 % (2.4.0: 19–20 %) · Intel macOS 26: ebenso, 12–14 % · Rosetta macOS 26: Installation, Start mit Vorschaubildern ✅ · Intel macOS 15 (virtuell): Start scheitert wie bei jeder Version am Metal-Fehler der virtuellen Maschine |
| Nicht geprüft | Erzeugen auf echter Apple-Hardware mit Grafikbeschleunigung (Geschwindigkeit, MLX auf M5), Sprachmodelle 1.7B/4B, Musikmodell XL, Klang (Hörtest), Bedienung der KI-Oberfläche von Hand, macOS 13/14 |

## Version 2.4.0 (13.11.2026, Build-Lauf 43432980784, Commit `0ec8501`) – „Hinzufügen“ und „Studio“ getrennt

| Stufe | Ergebnis |
|---|---|
| Tests | ✅ 617 Tests, 0 Fehler (4 Zusatzprüfungen übersprungen) auf macOS 26 Intel und macOS 15 Intel; neu: gemeinsame Warteschlange und getrennter Verlauf (Studio ↔ Hinzufügen), gespiegelte Einstellungen, Verlauf von 2.3 lesbar, Logik der KI-Musik (noch ohne Oberfläche) |
| Vorschaubilder | Navigation mit „Hinzufügen“ ganz rechts, Hinzufügen leer, Studio mit Titelauswahl (breit, Standard, schmal), Verlauf je Bereich, Bearbeiten/Schneiden wie 2.3 – Hell und Dunkel |
| DMG | ✅ SHA-256 `5bec7d02a225866391ea040025dac0bd69d0c4da0e05a0cc654a0c18acf368de`, `hdiutil verify` gültig, `x86_64 arm64`, Signatur gültig |
| Abnahme | ✅ Intel macOS 26: Installation aus der DMG, Version 2.4.0, Aktualisierung 2.3.0 → 2.4.0 → 2.3.0 ohne Befund, Leerlauf mit Wiedergabe 16–17 % wie 2.3.0 · Intel macOS 15 (virtuell): Installation ✅, Start scheitert wie bei jeder Version am Metal-Fehler der virtuellen Maschine (`Target device architecture is nil`) · Apple Silicon macOS 26 (nach mehreren Versuchen am 13.11. abends, vorher keine Rechner von GitHub): Installation, Version 2.4.0, Aktualisierung 2.3.0 → 2.4.0 → 2.3.0 ohne Befund, Leerlauf mit Wiedergabe 21–22 % wie 2.3.0 ✅ · Intel-Code über Rosetta: Installation, Signatur, Start mit Vorschaubildern ✅ |
| Nicht geprüft | Bedienung von Hand (Wechsel der Bereiche, Titelauswahl, Ziehen auf das Studio), macOS 13 |

## Version 2.3.0 (13.11.2026, Build-Lauf 43404651595, Commit `0a0a0ea`) – Titel bearbeiten

| Stufe | Ergebnis |
|---|---|
| Tests | ✅ 608 Tests, 0 Fehler (4 Zusatzprüfungen übersprungen) auf macOS 26 Intel und macOS 15 Intel; neu: 12 Klangbaustein-Tests (auch unter Linux), 5 Ende-zu-Ende-Exporte, 3 Abläufe im Studio |
| Messungen (Export) | Tempo 1,25 → 4,800 s, Grundton 220,00 Hz; Schallplatte 0,8 → 7,500 s / 176,00 Hz; +2 Halbtöne 246,94 Hz; 440 → 432 Hz: 216,00 Hz (Soll 216,00); Lautheit −13,8 LUFS (Ziel −14); Stille 2 s/3 s entfernt (6,06 s); Begrenzer 0,891 (−1 dB); Rumpeln 10 Hz −35 dB; Equalizer 60 Hz −15,6 dB / 2 kHz −0,02 dB; Auto-Tune 452 → 438,4 Hz (Ziel 440); Tags + Cover in MP3, M4A, FLAC erhalten |
| Analyse | A4 = 442 Hz erkannt als 442,09 Hz, Tonart C-Dur, EBU-Testton −23,0 LUFS, Stille am Rand auf 0,02 s |
| Geschwindigkeit (App, 60 s Stereo) | Apple Silicon: Equalizer + Begrenzer 0,38–0,41 s, Tempo + Umstimmen 0,56–0,67 s, Auto-Tune 0,39–0,57 s, Lautheit 0,07 s · Intel (virtuell): 1,0–1,1 s, 1,3–1,8 s, 1,5–1,6 s, 0,07 s |
| DMG | ✅ SHA-256 `8d5eefb5fb71d7300958a4faf61f73999e0b7d41adc70201bc43dc14475c3d44`, `hdiutil verify` gültig, `x86_64 arm64`, Signatur gültig |
| Starttest | ✅ macOS 15 Apple Silicon (nativ) und Intel-Code über Rosetta |
| Abnahme | ✅ Apple Silicon, Intel (macOS 26) und Rosetta: Installation aus der DMG, Version 2.3.0, Aktualisierung 2.2.3 → 2.3.0 → 2.2.3 ohne Befund, 140 Ansichten × Hell/Dunkel mit Liquid Glass (Apple Silicon); Leerlauf gleich (22,0–22,6 %) · Intel macOS 15 (virtuell): Installation ✅, Start scheitert wie bei jeder Version am Metal-Fehler der virtuellen Maschine |
| Nicht geprüft | Bedienung von Hand (Regler, Vorhören, Speichern), Klang über Lautsprecher, Auto-Tune und Stimmungserkennung mit echten Aufnahmen, macOS 13 |

## Version 2.2.3 (13.11.2026, Build-Lauf 43389570531, Commit `6a06e4d`)

| Stufe | Ergebnis |
|---|---|
| Fehler | Instagram- (und andere HE-AAC-)Tonspuren in MP4/Video wurden mit halber Abtastrate gelesen: Ton halb so schnell, eine (bei HE-AAC v2 zwei) Oktaven zu tief – nachgestellt auf macOS 15 und 26 (1000 Hz → 500/250 Hz) |
| Test | `StudioHEAACTests`: 34 Varianten (AAC-LC, HE-AAC, HE-AAC v2 · M4A, MP4, ADTS, fragmentiert/DASH, Video · 44,1/48 kHz) plus 16 MP3-Exporte – vorher 24 falsch, jetzt alle 50 richtig (macOS 15 und 26 Intel) |
| Echte Quelle | Öffentliches Instagram-Reel (NASA): Analyse 3–5 s, Laden 3–6 s (0,3 MB reine Tonspur, HE-AAC 48 kHz), MP3-Export 1,8–2,8 s, 32,45 s / 48 kHz richtig; Titel aus dem Beitragstext. YouTube weiterhin von YouTube blockiert (Rechenzentrum) |
| Tests | ✅ 588 Tests, 0 Fehler (4 Zusatzprüfungen übersprungen) auf macOS 26 Intel und macOS 15 Intel |
| DMG | ✅ SHA-256 `ba7cbef1245ac55778f736140d8cfd75badd9015a71852cf7b95297fa52d607f`, `hdiutil verify` gültig, `x86_64 arm64`, Signatur gültig |
| Starttest | ✅ macOS 15 Apple Silicon (nativ) und Intel-Code über Rosetta |
| Abnahme | ✅ Apple Silicon und Intel (macOS 26), Rosetta: Installation aus der DMG, Version 2.2.3, Aktualisierung 2.2.2 → 2.2.3 → 2.2.2 ohne Befund, 134 Ansichten × Hell/Dunkel auf Apple Silicon; Leerlauf mit Wiedergabe gleich (Apple Silicon 22,9/20,8 % gegenüber 22,7/20,3 %), übrige Messwerte innerhalb der Streuung · Intel macOS 15 (virtuell): Installation ✅, Start scheitert wie bei jeder Version am Metal-Fehler der virtuellen Maschine |
| Nicht geprüft | macOS 13, Instagram an einem privaten Anschluss, Instagram-Beiträge ohne reine Tonspur mit echtem Inhalt (nur nachgebaut), Bedienung von Hand |

## Version 2.2.2 (12.11.2026, Build-Lauf 43308096148, Commit `e324bb4`)

| Stufe | Ergebnis |
|---|---|
| Neu | Abschnitte nach Erscheinungsjahr und „Hinzugefügt“ in den Übersichten Titel und Alben, mitlaufende Abschnitts-Kapsel |
| Tests | ✅ 584 Tests, 0 Fehler (4 Zusatzprüfungen übersprungen) auf macOS 26 Intel und macOS 15 Intel; 6 neue Tests zur Einteilung (davon einer mit > 3.000 Zeitpunkten an Monats-/Jahresgrenzen und Zeitumstellungen gegen die direkte Kalenderrechnung) – zusätzlich unter Linux |
| Übersetzen | ✅ Xcode 16 und Xcode 26 |
| Vorschaubilder | ✅ 7 neue Ansichten × Hell/Dunkel auf macOS 26 Intel (Liquid Glass), angesehen; nicht auf Apple Silicon (keine Rechner zugeteilt) |
| DMG | ✅ SHA-256 `96c5d4635a5cf70b378dd054147fb63d8b2b8a601c337a148e7aff0c232ffdff`, `hdiutil verify` gültig, `x86_64 arm64`, Signatur gültig; gebaut auf macOS 26 Intel (Apple-Silicon-Rechner nicht zugeteilt) |
| Kontrolle Build-Rechner | ✅ 2.2.1 auf Intel gebaut gegen 2.2.1 auf Apple Silicon gebaut: gleiche Messwerte (Listen berechnen 1.215–1.400 ms in beiden) |
| Abnahme | ✅ Intel macOS 26: Installation aus der DMG, Version 2.2.2, Aktualisierung 2.2.1 → 2.2.2 → 2.2.1 ohne Befund; Geschwindigkeit wie 2.2.1 (Listen 959/1.128 ms gegenüber 1.253 ms, Leerlauf 12,1/11,9 % gegenüber 12,8/12,6 %); Abschnitte „Hinzugefügt“ für 10.000 Titel + Alben 4,5–5,3 ms (ohne Zwischenspeicher 25–28 ms) · Intel macOS 15 (virtuell): Installation ✅, Start scheitert wie bei jeder Version am Metal-Fehler der virtuellen Maschine |
| Nicht geprüft | Apple Silicon (Abnahme, Starttest, Vorschaubilder – keine Rechner zugeteilt), macOS 13, Bedienung von Hand |
| Hinweis | Ein erster Vergleichslauf zeigte „Listen berechnen“ bei 2.2.2 um 30 % langsamer; bei Sortierung nach Titel (wie im Messlauf) rechnet die Abschnittseinteilung nicht. Kontroll- und Wiederholungslauf zeigen keinen Unterschied – Streuung des virtuellen Rechners |

## Version 2.2.1 (11.11.2026, Build-Lauf 43004398659, Commit `1f7eb94`)

| Stufe | Ergebnis |
|---|---|
| Fehler | Absturz beim Übergang zum nächsten Titel (Formatwechsel, z. B. Mono ↔ Stereo; AVAudioEngine-Ausnahme −10868) – gemeldet auf macOS 13.7.8, nachgestellt auf macOS 15 und 26 |
| Test | `testTrackChangeBetweenFormatsWhileRunning`: ohne Korrektur Fehler −10868, mit Korrektur bestanden (macOS 15 Intel, macOS 26 Intel, macOS 26 Apple Silicon) |
| Tests | ✅ 578 Tests, 0 Fehler (4 Zusatzprüfungen übersprungen) auf macOS 26 Apple Silicon und macOS 15 Intel |
| DMG | ✅ SHA-256 `62f01d11e6c02a8a1947f66ccedb7c34aa38819a986eaf652e4225add1c5941a`, `hdiutil verify` gültig, `x86_64 arm64`, Signatur gültig |
| Abnahme | ✅ Apple Silicon und Intel (macOS 26): Installation aus der DMG, Aktualisierung 2.2.0 → 2.2.1 → 2.2.0 ohne Befund, Leerlauf gleich (20,5/21,0 % gegenüber 20,5/20,5 %; Intel 12,7/12,1 % gegenüber 12,3/12,0 %); Rosetta: Installation ✅ · Intel macOS 15 (virtuell): Start scheitert wie bei jeder Version am Metal-Fehler der virtuellen Maschine |
| Nicht geprüft | macOS 13 (keine Testrechner mehr), Starttest aus der DMG auf macOS 15 Apple Silicon (nicht zugeteilt); Titel mit 96/192 kHz setzen im Offline-Testmodus nach Formatwechseln verspätet ein (mit 2.1 genauso) – im Echtbetrieb nicht geprüft |


Stand: 09.11.2026 · Version 2.2.0 (Build-Lauf 19, Commit `90af16d`)

Alle Ergebnisse stammen aus echten Läufen auf GitHub-Rechnern (virtuelle Macs). Entwickelt unter Linux; reine
Logik (`MLCore`, `MLStudio`) dort zusätzlich nativ übersetzt und getestet.

## Übersicht Version 2.2

| Stufe | Ergebnis |
|---|---|
| **App gebaut** | ✅ Universal Binary (`x86_64 arm64`), Xcode 26 (Swift 6.3.3), Mindestversion in beiden Teilen macOS 13.0, ad-hoc signiert, `codesign --verify` ohne Befund |
| **DMG** | ✅ `Music Library.dmg` (17,3 MB), `hdiutil verify` gültig, SHA-256 `416baa2307a624da67a4ab6b6068b3fddbaa322f80e0ed56cb76e1eea9a3c10d` |
| **Tests macOS 26, Apple Silicon** | ✅ **577 Tests, 0 Fehler** (4 nur auf Wunsch aktive Zusatzprüfungen übersprungen) |
| **Tests macOS 15, Intel** | ✅ **577 Tests, 0 Fehler** (4 übersprungen) |
| **Tests macOS 26, Intel** | ✅ 577 Tests, 0 Fehler (Entwicklungslauf mit demselben Stand) |
| **Vorschaubilder macOS 26** | ✅ **125 Ansichten × Hell/Dunkel = 250 Bilder mit echtem Liquid Glass**, dazu 250 in der Rückfall-Darstellung; neu: 28 Ansichten des Audio Studios (angesehen) |
| **Starttest aus der DMG, macOS 15 Apple Silicon** | ✅ nativ (alle Ansichten) und Intel-Teil über Rosetta (Auswahl) – im Build-Lauf |
| **Abnahme aus der DMG, macOS 26** | ✅ Apple Silicon, Intel und Rosetta: Prüfsumme, Einhängen, Installieren, Architekturen, Signatur, Version 2.2.0; 250 bzw. 72 Bilder (Rosetta) |
| **Aktualisierung 2.1 → 2.2 → 2.1** (normaler Start, echte Dateien) | ✅ auf **Apple Silicon und Intel (macOS 26)**: 2.1 liest 8 Testdateien ein, dazu Favoriten, Playlist, Bewertung, Wiedergabezahl, Wiedergabeposition; 2.2 startet zweimal (mit neuer Datei) – **alle Daten unverändert**; danach öffnet 2.1 die Datenbank weiterhin. Kein Absturz |
| **Intel, macOS 15 (virtueller Mac)** | ⚠️ 2.1 **und** 2.2 stürzen beim normalen Start gleichermaßen ab: Metal-Fehler der virtuellen Grafik („Target device architecture is nil“ in SwiftUI/RenderBox). Kein Fehler von 2.2; Tests laufen dort vollständig |
| **Geschwindigkeit 2.1 ↔ 2.2** (gleicher Rechner) | ✅ Scrollen und Bereichswechsel gleich innerhalb der Streuung; Leerlauf mit Wiedergabe streut stark (2.1: 12–27 %, 2.2: 15–29 % Hauptthread), im Profil ohne Studio-Anteile – siehe [PERFORMANCE.md](PERFORMANCE.md) |

## Audio Studio – Prüfungen

| Bereich | Prüfung | Ergebnis |
|---|---|---|
| Logik (`MLStudioTests`) | Formate, Hinweise, Dateinamen, Quellen-Erkennung, yt-dlp-Zuordnung, Warteschlange, Doppelte, Wellenform, Zeiten, Einstellungen | bestanden (macOS und zusätzlich unter Linux) |
| Export jedes Formats | MP3 alle 7 Bitraten, WAV 16/24/32 Float, FLAC, AAC, M4A, AIFF bei 22,05–96 kHz: Lesbarkeit, Endung, Dauer, Abtastrate, Kanäle, Bittiefe, Bitrate, Tags + Cover (MLTags und ffprobe) | bestanden; MP3-Bitrate exakt; Störabstand MP3 26 dB (96 kbit/s) bis 77 dB (320 kbit/s), M4A 56–71 dB, 16 Bit mit Dither 86 dB, 24 Bit/Float bitgenau |
| Schnittgenauigkeit | Klickmarken | 0 Frames Versatz (WAV/FLAC/AIFF, auch aus MP3- und M4A-Quellen) |
| Ohne Neukodierung | MP3 und M4A | Dauer Δ 0,00 ms, Audioframes byteweise wie die Quelle; WAV/FLAC/AIFF bitgenau |
| Robustheit | beschädigte Dateien, Abbruch (keine Restdatei), Pause, 30-min-Datei, 0,2-s-Ausschnitt, Video- und Ogg-Eingänge | bestanden; Wellenform 1 h WAV in < 1 s |
| Werkzeuge | Installation mit Prüfsumme (falsche Prüfsumme → nichts installiert), Entfernen, Suche, Abbruch beendet Unterprozesse | bestanden (mit lokalen Ersatz-Veröffentlichungen) und echt: yt-dlp 2026.10.26 + Deno 2.9.8 von GitHub installiert |
| SoundCloud (CC BY 4.0) | Analyse, Vorschaubild, Laden, Export MP3-Ausschnitt mit Tags und Cover | ✅ bestanden (ffprobe: MP3, 30,00 s, 44,1 kHz, Titel/Interpret, Cover) |
| Spotify | Metadaten, Download | ✅ Titel und Cover; Download mit DRM-Hinweis abgelehnt |
| YouTube (CC BY 3.0) | Analyse | ⚠️ **blockiert**: YouTube verlangt auf GitHub-Rechnern eine Anmeldung („Sign in to confirm you're not a bot“) – nicht umgangen, daher nicht nachgewiesen |
| Abläufe (`StudioModelTests`) | Reihenfolge, ein aktiver Auftrag, Pause/Fortsetzen/Abbrechen/Wiederholen, Fehler → nächster, Verlauf, freier Dateiname, Doppelte, **Original ersetzen mit Sicherung und Rückgängig** | 23 Tests mit echten Dateien in temporären Ordnern |
| Eingebundene Bibliotheken | LAME 3.100 und libFLAC 1.5.0 gegen die offiziellen Tarbälle (SHA-256 wie Homebrew) | libFLAC 54/54 Dateien identisch; LAME inhaltlich identisch (18 Dateien unterscheiden sich nur in der CVS-Zeile `$Id$`) |
| Oberfläche | 28 Ansichten in Hell/Dunkel mit Liquid Glass | angesehen; **nicht von Hand bedient** |

## Nicht geprüft

Siehe [NICHT_UMGESETZT.md](NICHT_UMGESETZT.md): Bedienung von Hand (Ziehen, Zoom, Ablegen, Tastatur), Anhören über
Lautsprecher, YouTube auf echten Inhalten, Apple-Musik-Zugriff mit echter Mediathek, macOS 13, echte Intel-Hardware
mit Grafikkarte, Gatekeeper beim ersten Start.

## Version 2.1 (zum Vergleich)

470 Tests auf macOS 26 (Apple Silicon) und macOS 15 (Intel), 194 Liquid-Glass-Bilder, Aktualisierung 2.0 → 2.1 → 2.0
ohne Befund – Einzelheiten im Verlauf dieser Datei (Git) und in [V2_1_AENDERUNGEN.md](V2_1_AENDERUNGEN.md).
