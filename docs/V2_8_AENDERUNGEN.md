# Version 2.8 – Mehrfach-Schnitt und Music Visualizer

Zwei Erweiterungen in einer Version. Bedienung, Navigation, Design, Audio-Wiedergabe und gespeicherte Daten bleiben
wie in 2.7; die Bibliotheksdatenbank wird **nicht** verändert.

1. **Erweiterter Audio-Schnitt** – beliebig viele Bereiche entfernen oder behalten, Schnittpunkte, weiche
   Übergänge, Rückgängig/Wiederherstellen, Entwürfe, Vorhören des Ergebnisses und Export – auf „Hinzufügen“, im
   Studio und aus der Titelbearbeitung.
2. **Music Visualizer** – fünf eigenständige Themes (Spectrum Glass, Liquid Waves, Neon Pulse, Orbital Sound,
   Aurora Flow), echte Echtzeit-Analyse der Wiedergabe, drei Darstellungen (schwebendes Fenster, erweitert,
   Vollbild), Umschalter in der Player-Leiste.

---

## 1. Erweiterter Audio-Schnitt

### Wo

- **Hinzufügen** (⌘9): jede Quelle mit Wellenform (Datei oder geladene Internet-Quelle).
- **Studio** (⌘7): Titel der Bibliothek schneiden – und in „Titel bearbeiten“ zusammen mit Klang, Tempo usw.
- **Titelbearbeitung**: „Informationen bearbeiten …“ hat unten die Schaltfläche **„Audio schneiden …“** – sie öffnet
  den Titel im Studio (ohne offene Änderungen schließt sich das Fenster).

Alle drei nutzen dieselbe Karte **„Schnitt“** (vorher „Ausschnitt“ bzw. „Beschneiden“).

### Bedienung

| Aktion | So geht's |
|---|---|
| Bereich markieren | In der Wellenform ziehen (rahmt den Bereich ein). **⌘-Ziehen** fügt eine weitere Markierung hinzu. Doppelklick markiert den Abschnitt zwischen zwei Kanten bzw. Schnittpunkten |
| Markiertes entfernen | **⌫** bzw. „Entfernen“ – mehrere Markierungen auf einmal. Danebenliegende Bereiche werden automatisch zusammengefügt |
| Nur Markiertes behalten | „Nur Markierung behalten“ – Anfang/Ende auf die äußeren Grenzen, die Lücken dazwischen werden entfernt (eine Markierung = der bisherige „Ausschnitt“) |
| Schnitt setzen | **B** bzw. „Schnitt setzen“ setzt einen Schnittpunkt am Abspielkopf (teilt einen Abschnitt, z. B. für den Doppelklick). Rechtsklick → „Schnitt hier setzen“ |
| Verschieben | Ränder entfernter Bereiche und Schnittpunkte mit der Maus ziehen; Anfang/Ende wie bisher über die Griffe. Einrasten an Kanten, Schnittpunkten und Abspielkopf (6 px), **⌥** schaltet das Einrasten aus. Einen entfernten Bereich auf null zusammenschieben stellt ihn wieder her |
| Wiederherstellen | Rechtsklick in einen entfernten Bereich → „Diesen Bereich wiederherstellen“, oder Markierung darüberziehen → „Wiederherstellen“, oder in der Liste „Entfernte Bereiche“ |
| Genaue Zeiten | Liste „Entfernte Bereiche“ unter der Wellenform: Anfang/Ende als Zeitfelder (↑/↓ ändern um 0,1 s, ⇧ um 1 s), Länge, „Ab hier vorhören“, „Wiederherstellen“ |
| Rückgängig | **⌘Z** / **⇧⌘Z** (unbegrenzt bis 200 Schritte) – auch Anfang/Ende und „Ganze Datei“ |
| Navigation | ←/→ 1 s (⇧ 10 s, ⌥ 10 ms), **Komma/Punkt** zur vorigen/nächsten Kante, Zoom wie bisher (Regler, ⌘-Mausrad, Trackpad) |
| Vorhören | Leertaste. Schalter **Original | Ergebnis**: „Ergebnis“ überspringt entfernte Bereiche – so klingt der fertige Titel, mit denselben weichen Übergängen wie im Export |
| Alles zurück | „Gesamten Schnitt zurücksetzen“ (rückgängig machbar) |

Die Wellenform zeigt entfernte Bereiche **abgedunkelt und schraffiert** mit gestrichelten Rändern und ihrer Länge
(„−0:11.5“), die Balken darin sehr blass. Markierungen haben einen Rahmen, Schnittpunkte eine gestrichelte Linie mit
Raute. Unter der Wellenform: **„Ergebnis 3:45.200 · 3 Bereiche entfernt“** und eine maßstäbliche Leiste der
behaltenen Abschnitte.

### Entwürfe

Der Schnitt wird während der Arbeit nach kurzer Pause gespeichert (`~/Library/Application Support/Music Library/
Audio Studio/Schnitte/`, eine kleine Datei je Quelle). Wird die Quelle später wieder geöffnet, geht es dort weiter –
Meldung „Letzter Schnitt fortgesetzt“ mit **„Verwerfen“**. Der Entwurf gehört zur Datei (Größe und Änderungsdatum):
Ist die Datei inzwischen eine andere, wird er nicht angewendet. Nach erfolgreichem Export ist er erledigt; alte
Entwürfe räumt die App auf (höchstens 300, älter als 120 Tage).

### Export – Datensicherheit und Qualität

- Das **Original bleibt unverändert**. Neue Datei oder „Original ersetzen“ wie bisher; Ersetzen nur nach Bestätigung,
  mit Sicherung und „Rückgängig“ im Verlauf. Vor dem Ersetzen prüft die App die Länge der neuen Datei gegen die
  erwartete Länge des Ergebnisses.
- Metadaten (Titel, Interpret, Album, Genre, Jahr, Cover, Liedtext) werden übernommen; das Ergebnis wird in die
  Bibliothek aufgenommen.
- **Übergänge:** An jeder Schnittstelle werden 10 ms weich überblendet (gleichmäßige Kosinus-Kurve aus dem Material
  direkt an der Schnittstelle). Das Ergebnis ist **auf das Sample genau** so lang wie die behaltenen Abschnitte
  zusammen, die Überblendung kann nicht übersteuern.
- **Verlustfreie Formate** (WAV, AIFF, FLAC, ALAC) bleiben verlustfrei; außerhalb der 10-ms-Übergänge sind die
  Samples bitgleich mit dem Original (Test mit 24 Bit/48 kHz).
- **MP3 und AAC mit entfernten Bereichen** werden mit **gleicher Bitrate neu kodiert** (bei 256–320 kbit/s praktisch
  nicht hörbar). Der Dialog sagt das vorher. Nur Anfang/Ende ohne entfernte Bereiche: wie bisher ohne Neukodierung
  an Frame-Grenzen.
- Alle bisherigen Formate und Qualitätsstufen funktionieren unverändert.
- Verlauf: „… · 3 Bereiche entfernt (−0:41)“.

### Technik

`MLStudio/CutList.swift` (Schnitt als Wert: Anfang/Ende, entfernte Bereiche, Schnittpunkte, Normalform, Zeit-Umrechnung
Quelle ↔ Ergebnis), `MLStudio/JoinPlan.swift` (Zonen und Überblendungen auf Frame-Ebene), `MLStudio/CutDraft.swift`
(Entwürfe), `StudioEngine/Decoding/SegmentedPCMReader.swift` (liest die behaltenen Abschnitte als einen Datenstrom –
Export, Messung und Vorhören nutzen ihn ohne weitere Änderungen), `MusicLibrary/Studio/StudioCutEditing.swift`
(Bedienlogik, Rückgängig, Entwürfe), `Studio/Views/StudioCutViews.swift` und `StudioWaveformViews.swift` (Oberfläche).

---

## 2. Music Visualizer

### Ein- und ausschalten

In der Player-Leiste links neben Tonhöhe und Equalizer: **Schalter mit Symbol** (drei kleine Balken, bei „Ein“ rosé
und in Bewegung). Klick schaltet den Visualizer ein bzw. aus – in der zuletzt verwendeten Darstellung. Der kleine
Pfeil daneben öffnet **Darstellung und Theme** mit lebendigen Vorschauen. Außerdem: Menü „Darstellung“ →
„Visualizer einschalten“ (**⌥⌘V**), „Visualizer im Vollbild“ (**⇧⌥⌘V**), Theme und Darstellung; Einstellungen →
Player → „Music Visualizer“. Die Wiedergabe läuft dabei immer ungestört weiter.

Warum ein Schalter und kein Schieberegler: Es gibt nur Ein/Aus; ein Regler würde eine Stufe vortäuschen, die es nicht
gibt, und nimmt in der Leiste mehr Platz.

### Drei Darstellungen

| Darstellung | |
|---|---|
| **Fenster** | Eigenes, schwebendes Fenster – verschiebbar (auch an der Fläche selbst), Größe frei, bleibt über allen Bereichen sichtbar („Fenster immer im Vordergrund“ abschaltbar). Position und Größe bleiben gespeichert |
| **Erweitert** | Große Glasfläche im Hauptfenster über dem Inhalt des Bereichs; Navigation, Seitenleiste (Warteschlange, Liedtext) und Player bleiben bedienbar, die Fläche folgt der Fenstergröße |
| **Vollbild** | Ganzer Bildschirm (macOS-Vollbild mit eigenem Space). Bedienelemente nur bei Mausbewegung, Zeiger verschwindet von selbst; **Esc** oder „Vollbild beenden“ führt zurück zur Darstellung davor. Kleine Wiedergabesteuerung und Titel blenden sich mit ein |

Doppelklick auf die Fläche schaltet Vollbild ein/aus. Im Visualizer-Fenster wechseln **←/→** das Theme, die
Leertaste spielt/pausiert. Theme und Darstellung bleiben über den Neustart gespeichert; die App startet ohne
Visualizer.

### Die fünf Themes

| Theme | Gestaltung | Reaktion |
|---|---|---|
| **Spectrum Glass** | 48 Frequenzbalken aus Glas: durchscheinender Verlauf, Glanzkante, heller Rand, schwebende Spitzen, Spiegelung auf einer Glasfläche, wandernder Lichtschein | Balken = Spektrum (30 Hz – 16 kHz), Bass hebt den Lichthof, Höhen die Glanzlichter |
| **Liquid Waves** | Fünf durchscheinende Wellen übereinander mit Lichtkanten, leichtem Lichtspiel unter der Oberfläche und Glanzpunkten | hinten fein (Höhen), vorn breit (Bass), Form aus dem Spektrum |
| **Neon Pulse** | Dunkler Grund, feine Leuchtlinien: Ring, Spektrum als geschlossene Linie, langsam drehendes Sechseck, Lichtpunkte; Farben wandern langsam | Ring pulsiert mit dem Bass, Bass-Impulse lösen einen Ring nach außen, Sechseck = Mitten, Punkte = Höhen |
| **Orbital Sound** | Leuchtender Kern als Glaskugel, geneigte Umlaufbahnen mit Monden (vor und hinter dem Kern – Tiefe), Teilchen | Kern = Bass, Monde und Bahnen = Mitten, Teilchen = Höhen |
| **Aurora Flow** | Polarlicht: drei Vorhänge aus fließendem Licht (unten Grün/Türkis, oben Violett/Rosé), Sterne, Horizontlicht – bewusst ruhig | Pegel = Helligkeit, Mitten = Ziehen der Vorhänge, Höhen = Flimmern der Strahlen |

Alle außer Neon Pulse gibt es hell und dunkel (folgt der App); Vollbild ist immer dunkel. Bei „Bewegung reduzieren“
(System oder Einstellung „Animationen“) fallen Impulse und Wellenbewegung deutlich ruhiger aus.

### Echte Echtzeit-Analyse

- Abgriff hinter dem Begrenzer der Wiedergabekette (derselbe wie für die Klangvisualisierung der Player-Designs, vor
  der Lautstärke) – der Visualizer zeigt, was zu hören ist, unabhängig von der Lautstärke.
- Der Audio-Thread kopiert nur Abtastwerte in einen Ringpuffer (keine Sperre, keine Speicheranforderung); die FFT
  (4096 Punkte, Hann-Fenster, vDSP) rechnet je Bild im Hauptthread – rund 10 µs.
- 48 logarithmische Bänder (30 Hz – 16 kHz) mit +3 dB je Oktave Ausgleich, **automatische Aussteuerung** (leise
  Klassik und laut gemasterte Elektronik füllen die Anzeige gleich), weich: Anstieg ≈ 60 ms, Abfall ≈ 0,3 s nach
  echter Zeit; ein einzelner Knackser hebt ein Band kaum. Bass-Impulse brauchen einen deutlichen Anstieg und
  höchstens einen je 0,2 s.
- Pause, Stopp, Titelwechsel: ohne neue Abtastwerte klingt alles ruhig aus; danach hält die Darstellung an (das
  letzte Bild bleibt stehen) und läuft beim Fortsetzen sofort weiter.

### Leistung

- Gezeichnet wird mit Metal: ein bildschirmfüllendes Dreieck je Bild, die Themes werden pro Bildpunkt berechnet
  (keine Geometrie, keine Texturen). Die Shader werden einmal im Hintergrund übersetzt (beim ersten Darüberfahren
  über den Schalter) und weich eingeblendet.
- Je Bild **keine Speicheranforderungen** der App (feste Puffer, Werte per `setFragmentBytes`).
- **Auflösungsbudget**: weiche Themes brauchen keine volle Retina-Auflösung – höchstens ≈ 3,2 Mio. Bildpunkte auf
  Apple Silicon, ≈ 2 Mio. auf Intel; bei hoher GPU-Last (> 9 ms je Bild) wird es schrittweise gesenkt, bei Reserve
  wieder angehoben.
- **Nicht sichtbar = keine Arbeit**: verdeckt, minimiert, in einem anderen Space, ohne Wiedergabe ausgeklungen →
  angehalten. Ausgeschaltet: kein Fenster, keine Analyse, kein Zeitgeber.
- Theme-Vorschauen: 30 Bilder/s in kleiner Auflösung, nur solange die Auswahl offen ist.

### Technik

`MLCore/Audio/Visualizer/VisualizerAnalysis.swift` (Themes, Darstellungen, Analyse – unter Linux getestet),
`Audio/AudioEngine.swift` (`LevelMeter.spectrum(into:)`), `Visualizer/MusicVisualizer.swift` (Zustand, Aufbereitung je
Bild), `Visualizer/VisualizerShaders.swift` (Metal-Shader der fünf Themes), `Visualizer/VisualizerRenderer.swift`,
`Visualizer/VisualizerViews.swift`, `Visualizer/VisualizerWindows.swift`.

---

## Gespeicherte Daten

- **Bibliotheksdatenbank:** unverändert (keine neue Tabelle, keine Migration).
- **Einstellungen:** drei neue Schlüssel (Theme, Darstellung, Fenster im Vordergrund) – ältere Versionen ignorieren sie.
- **Neu:** Ordner `Schnitte` mit Entwürfen (klein, wird aufgeräumt); Fensterposition des Visualizers.
- Originaldateien werden nur nach Bestätigung ersetzt – mit Sicherung und „Rückgängig“ wie bisher.

## Checkliste zum Ausprobieren (etwa 10 Minuten)

**Schnitt**
1. Studio (⌘7) → einen Titel wählen. In der Wellenform zwei Stellen ziehen (die zweite mit ⌘) → ⌫. Entfernte
   Bereiche erscheinen schraffiert, darunter „Ergebnis … · 2 Bereiche entfernt“.
2. Leertaste: „Ergebnis“ springt über die entfernten Stellen, die Übergänge klingen sauber. Auf „Original“
   umschalten und vergleichen.
3. ⌘Z, ⇧⌘Z; einen Rand eines entfernten Bereichs ziehen; Rechtsklick → „Diesen Bereich wiederherstellen“.
4. Studio verlassen und den Titel wieder öffnen → „Letzter Schnitt fortgesetzt“.
5. „Als neue Datei“ speichern → neue Datei in der Bibliothek, richtige Länge, Cover/Tags da; Original unverändert.
6. „Informationen bearbeiten …“ eines Titels → „Audio schneiden …“ öffnet ihn im Studio.
7. „Hinzufügen“ (⌘9): eine Datei öffnen, zwei Bereiche entfernen, exportieren.

**Visualizer**
1. Musik abspielen, Schalter in der Player-Leiste → Fenster erscheint, Musik läuft weiter.
2. Pfeil neben dem Schalter → alle fünf Themes nacheinander wählen; Vorschauen bewegen sich.
3. Darstellung „Erweitert“, Fenster vergrößern/verkleinern, Warteschlange öffnen.
4. Vollbild (Doppelklick) – Maus ruhig halten (Leiste verschwindet), bewegen (kommt zurück), Esc.
5. Pause → Darstellung klingt aus und bleibt stehen; Weiter → läuft sofort. Nächster Titel.
6. App beenden und neu starten → Schalter: gleiche Darstellung, gleiches Theme.
7. Aktivitätsanzeige: CPU der App mit Visualizer im Fenster und im Vollbild beobachten (Erwartung: gering).
