# Version 2.8.1 – Visualizer und Audio-Schnitt korrigiert und verbessert

Gezielte Verbesserungen an zwei Bereichen von 2.8.0. Bibliothek, Navigation, Design, Player-Funktionen und
Audio-Wiedergabe bleiben unverändert; die Bibliotheksdatenbank wird **nicht** verändert.

1. **Music Visualizer – zwei Darstellungen:** echtes Vollbild (wie bisher) und ein **anpassbares Fenster im
   Hauptfenster** (verschieben, Größe ändern, Bibliothek bleibt bedienbar). Die dritte Auswahl entfällt.
2. **Music Visualizer – fünf neue Themes:** Spectrum Glass, Liquid Waves, Neon Pulse und Orbital Sound von Grund auf
   neu, **Prism Dimension** ersetzt Aurora Flow. Mehrere Szenen je Theme, echte 3D-Elemente, Feedback-Effekte auf der
   GPU, feinere Audioanalyse.
3. **Audio-Schnitt:** Nach zwei neu gesetzten Schnittpunkten fragt das Studio
   „Möchtest du den Bereich zwischen diesen beiden Schnittpunkten auswählen?“ – „Ja“ markiert genau diesen Bereich,
   die Schnittpunkte bleiben eigenständig verschiebbar.

---

## 1. Ursachen in 2.8.0

| Problem | Ursache |
|---|---|
| Eine Darstellung „tut nichts“ | Die Darstellung „Fenster“ öffnete ein eigenes macOS-Fenster. Läuft die Musikbibliothek selbst im macOS-Vollbild (eigener Space), erscheint ein neues Fenster auf einem anderen Space bzw. hinter dem Vollbild – auf dem Bildschirm passiert scheinbar nichts. Dazu kam die Darstellung „Erweitert“, die das ganze Hauptfenster bedeckte. |
| Bereich zwischen zwei Schnittpunkten nicht ausgewählt | Schnittpunkte und Markierungen waren in 2.8.0 völlig getrennt: Ein Schnittpunkt teilt nur einen Abschnitt; markiert wurde ausschließlich durch Ziehen oder Doppelklick. Zwei Schnittpunkte führten deshalb nie zu einer Auswahl. |

## 2. Music Visualizer – Darstellungen

| | Vollbild | Fenster im Hauptfenster |
|---|---|---|
| Wo | eigener Space, Menüleiste und Dock ausgeblendet | über dem Inhalt des aktiven Bereichs, zwischen Navigation und Mini-Player |
| Bedienung | Bedienleiste bei Mausbewegung (Theme, „Zurück ins Fenster“, Ausschalten), Zeiger verschwindet nach kurzer Zeit; **Esc** führt zurück ins Fenster, ←/→ wechseln das Theme, Leertaste spielt/pausiert | an **jeder Stelle ziehen** verschiebt das Fenster, **Kanten und Ecken** ändern die Größe (mit passendem Mauszeiger), sanftes Einrasten an den Rändern; beim Darüberfahren erscheinen Titel, Theme-Auswahl, Vollbild und Schließen; **Doppelklick** öffnet das Vollbild |
| Bibliothek | – | bleibt voll bedienbar: Titel, Alben, Playlists wählen, Bereiche wechseln, Warteschlange öffnen – der Visualizer läuft weiter |
| Größe | ganzer Bildschirm | frei, mindestens 300 × 190 pt; passt sich jeder Größe an; Lage und Größe bleiben gespeichert (auch über den Neustart) und werden bei kleinerem Hauptfenster eingepasst |

- Das Vollbild öffnet sich genau dort, wo das Fenster liegt, und kehrt beim Verlassen dorthin zurück (auch über das
  grüne Ampellicht oder Mission Control). Danach wird das Vollbild-Fenster geschlossen – es gibt kein zweites,
  verlorenes Fenster mehr.
- Einstellungen → Darstellung → Music Visualizer: Umschalter „Fenster | Vollbild“, „Fenster zurücksetzen“
  (Standardgröße unten rechts). Menü Darstellung: Visualizer ein/aus (⌥⌘V), Theme, Darstellung, Vollbild (⇧⌥⌘V).
- Wiedergabe: Ein-/Ausschalten und jeder Wechsel der Darstellung berühren die Wiedergabe nicht (Test).
- Solange der große Player offen ist, ist das Fenster ausgeblendet (es rechnet dann nicht mit).

## 3. Music Visualizer – die fünf Themes

Alle Themes laufen auf der GPU (Metal) mit **Feedback**: Jedes Bild liest das vorige (verzerrt, gezoomt, gedreht,
abklingend) – daraus entstehen Spuren, Tunnel, Schleier und Farbsäume, wie bei klassischen Musikvisualisierungen.
Jedes Theme hat **mehrere Szenen**, zwischen denen es weich überblendet: bei einem deutlichen Energiesprung (Drop)
oder spätestens nach 32 Sekunden Musik. Je Szene ändern sich Anordnung, Farben, Richtung und Formen.

| Theme | Szenen | Bass | Mitten | Höhen |
|---|---|---|---|---|
| **Spectrum Glass** | (A) drei Reihen Glasbalken auf einem spiegelnden Glasboden in Perspektive, (B) Glasring mit Spektrum außen, Spitzen innen gegenläufig und einer Glaslinse, die das Bild unendlich vergrößert, (C) **Spektrum-Tunnel** – jeder Augenblick wird zu einem Ring, der auf den Betrachter zufliegt | Ring pulsiert, Spuren schneller, jeder Schlag schickt einen hellen Ring durch den Tunnel | mittlere Reihe, Drehung | Glanz auf dem Glas, aufsteigende Lichtfunken |
| **Liquid Waves** | (A) Meer aus Licht in Perspektive mit Polarlichtern, die sich im Wasser spiegeln, (B) sechs Bahnen aus Licht wie Seide in der Tiefe – vorn vom Bass, hinten von den Höhen bewegt | Ringwellen über das Meer, Wogen durch die Seidenbahnen, leuchtende Kämme | Dünung, farbige Höhenlinien, Polarlichter | Kräuseln, Glanz |
| **Neon Pulse** | (A) Tunnel aus Neon-Polygonen (4–7 Ecken), der auf den Betrachter zufliegt, Fluchtpunkt wandert, Bögen bauen sich auf und lösen sich, (B) Würfel und Oktaeder aus Leuchtkanten, frei im Raum rotierend; jede Szene in einer eigenen Farbfamilie | Lichtring aus der Mitte, Körper dehnen sich | Drehung, Tempo | Ecken funkeln, Punktring |
| **Orbital Sound** | (A) Planetensystem, (B) Armillarsphäre mit Ringen in verschiedenen Ebenen; Plasmakern mit Korona, Monde auf geneigten Ellipsen, zwei kristalline Körper, Teilchengürtel, Sterne und Nebel; kreisende Kamera | Kern und Korona, Kamera rückt bei Schlägen heran, Körper dehnen sich | Umlaufgeschwindigkeit, Größe der Monde, Ringe | Funkeln im Teilchengürtel, äußerer Ring |
| **Prism Dimension** (neu) | (A) Ring schwebender Kristalle, (B) großer Kristall mit Begleitern vor einem Kaleidoskop aus Licht; echte Lichtbrechung je Farbkanal (Dispersion), wandernde Spektralbänder im Glas, Fresnel-Reflexe, leuchtende Kanten, spektral aufgefächerte Lichtstrahlen, Lichtflächen, Splitter | prismatische Lichtwelle, Kristalle dehnen sich und rücken auseinander | Drehung, Lichtflächen | Kanten glitzern, Splitter |

- Hell/Dunkel: Spectrum Glass und Liquid Waves folgen dem Erscheinungsbild; Neon Pulse, Orbital Sound und Prism
  Dimension sind immer dunkel.
- Kleine Fenster: Alle Themes sind auf kleine Flächen ausgelegt (geprüft mit 360 × 220 Bildpunkten).
- „Bewegung reduzieren“ (Bedienungshilfen) verlangsamt alle fließenden Bewegungen.

### Audioanalyse

Die Analyse aus 2.8.0 (48 Bänder aus einer 4096er-FFT hinter dem Begrenzer, automatische Pegelanpassung, Schlag-
Erkennung) bleibt die Grundlage. Neu für die komplexeren Animationen:

- **schnelle** Werte für Bass, Mitten und Höhen (Ansprechzeit ~10 ms) neben den weichen – Impulse für Stöße, weiche
  Werte für fließende Bewegung,
- langsame **Grundenergie** (4 s) – daraus die Erkennung von Drops,
- **Szenenzähler** (weich überblendet), **Schlagzähler** und **Zeit seit dem letzten Schlag** (für Ringwellen,
  Lichtwellen und Tunnelringe, die vom Schlag aus wandern).

Die Aufbereitung läuft wie bisher im Hauptthread in wenigen Mikrosekunden je Bild und liest das Spektrum ohne Sperren
aus dem Audio-Thread – die Wiedergabe wird nicht beeinflusst.

### Technik

- Neues Modul **MLVisualizer** (Renderer, Shader, Aufbereitung, synthetischer Test-Song) – genutzt von der App und
  vom neuen Vorschau-Werkzeug **VisRender**.
- Je Bild zwei GPU-Durchgänge: Theme mit Feedback in eine Gleitkomma-Textur (`rgba16Float`, zwei im Wechsel), dann
  Ausgabe mit weicher Lichterkurve und Rauschen gegen Farbstufen. Beim Ändern der Fenstergröße wird das letzte Bild
  übernommen (kein Aufblitzen) und höchstens alle 0,1 s neu angelegt.
- Auflösungsbudget wie in 2.8.0 (Apple Silicon 3,2 MP, Intel 2 MP), bei hoher GPU-Last automatisch weniger.
- Workflow **„Visualizer“** (nur von Hand): übersetzt die Shader, spielt einen synthetischen Song (ruhig, Aufbau,
  Drop, Breakdown, zweiter Drop) durch die echte Analyse und zeichnet alle Themes – Einzelbilder, Bewegungsstreifen,
  helle Variante, kleine Größe, GPU-Zeiten. So wurden die Themes entwickelt und geprüft.

## 4. Audio-Schnitt – Auswahl zwischen zwei Schnittpunkten

| Schritt | Verhalten |
|---|---|
| Ersten Schnittpunkt setzen | **B**, „Schnitt setzen“ oder Rechtsklick → „Schnitt hier setzen“ – keine Abfrage |
| Zweiten Schnittpunkt setzen | über der Wellenform erscheint: **„Möchtest du den Bereich zwischen diesen beiden Schnittpunkten auswählen?“** mit Zeiten und Länge; der Bereich ist gestrichelt umrandet |
| **Ja** (oder Eingabe) | genau der Bereich zwischen den beiden Schnittpunkten ist markiert |
| **Nein** (oder Esc) | beide Schnittpunkte bleiben, nichts wird markiert; ein anderer Bereich lässt sich wie gewohnt markieren |

Nach „Ja“:

- **Linken bzw. rechten Schnittpunkt ziehen** – die Markierung folgt (verkürzen, verlängern). Die Schnittpunkte
  bleiben eigenständig, verschmelzen nicht und behalten ihre Verschiebbarkeit.
- **Entfernen** (⌫ bzw. „Entfernen“) nimmt genau den markierten Bereich aus dem Ergebnis; Vorhören und Export nutzen
  dieselbe Schnittliste. Danach lassen sich die Ränder des entfernten Bereichs wie bisher ziehen.
- **Auswahl aufheben**: Esc oder Klick in die Wellenform.
- **Mehrere Bereiche**: Jedes neue Paar fragt erneut; „Ja“ fügt die neue Auswahl zu Auswahlen aus früheren
  Abfragen hinzu – mehrere Bereiche lassen sich so in einem Schritt entfernen. Vorhandene entfernte Bereiche
  bleiben unberührt.

Die Abfrage erscheint **nur**, wenn wirklich zwei neue Schnittpunkte gesetzt wurden – nie beim Verschieben. Ein
weiterer neuer Schnittpunkt während der Abfrage gilt als „Nein“ und beginnt ein neues Paar; Rückgängig, Zurücksetzen
und eine neue Quelle verwerfen eine offene Abfrage.

Zusätzlich intuitiver: **Ränder jeder Markierung lassen sich direkt ziehen** (auch bei gezogenen oder per Doppelklick
gesetzten Markierungen); auf null gezogen hebt die Markierung auf. Der Hinweis in der Werkzeugleiste nennt die neue
Möglichkeit.

## 5. Gespeicherte Daten

- **Bibliothek, Playlists, Bewertungen, Zähler:** unverändert, keine Änderung an der Datenbank.
- **Einstellungen:** Die Darstellung „Erweitert“ aus 2.8.0 wird beim Lesen zum Fenster im Hauptfenster, das Theme
  „Aurora Flow“ zu „Prism Dimension“. Neu gespeichert wird Lage/Größe des Visualizer-Fensters; der Schalter
  „Fenster im Vordergrund“ entfällt. Eine Rückkehr zu 2.8.0 liest diese Einstellungen wie unbekannte Werte
  (Standard-Theme bzw. -Darstellung); alle anderen Einstellungen bleiben.
- **Schnitt-Entwürfe:** Format unverändert.

## 6. Tests

- Visualizer: genau zwei Darstellungen; Ein/Aus und alle Wechsel ohne Einfluss auf die Wiedergabe; Vollbild öffnet
  an der Lage des Fensters, Rückkehr über Esc, Schaltfläche, grünes Ampellicht; Lage/Größe gespeichert und an
  kleinere Fenster angepasst; Theme-Wechsel und Speicherung; alte Werte aus 2.8.0; Werteblock 480 Byte passend zum
  Shader; echter Signalweg (Bass/Höhen/Pause); alle fünf Shader übersetzt, zeichnen sichtbar, unterscheiden sich
  deutlich, reagieren auf Pegel und bewegen sich; synthetischer Song: ruhiger Teil leiser als der Drop, Bass-Impulse
  nur im Drop, Szenenwechsel, Schläge gezählt; GPU-Zeiten.
- Schnitt: zwei neue Schnittpunkte → Abfrage mit exakt dem Bereich; Nein ändert nichts; Verschieben fragt nicht;
  Ja markiert exakt; linken/rechten Schnittpunkt einzeln verschieben (Markierung folgt); zweites Paar ergänzt;
  Entfernen und Vorhören/Export mit genau diesen Bereichen; vorhandene Bereiche unberührt; Auswahl aufheben;
  Markierungsränder ziehen; Rückgängig verwirft die Abfrage; dritter Punkt während der Abfrage.
- Vorschaubilder: Visualizer-Fenster im Hauptfenster (Standard, groß mit Bedienelementen, mit Warteschlange,
  kleines Hauptfenster), alle Themes hell/dunkel, Vollbild, Auswahl – dazu alle bisherigen Szenarien.
- Alle bisherigen automatischen Tests laufen weiter.
