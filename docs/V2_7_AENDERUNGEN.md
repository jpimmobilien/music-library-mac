# Version 2.7 – Scrollposition, ruhiges Scrollen, Zufall mit Ausschlüssen, Cover-Fehler

Gezieltes Verbesserungs-Update ohne Redesign. Bedienung, Navigation, Design, Audio-Engine und gespeicherte Daten
bleiben, wie sie sind. Vier Punkte:

1. **Scrollposition bleibt erhalten** – zurück aus einem Album (Interpret, Genre, Playlist …) landet man genau dort,
   wo man war.
2. **Ruhiges Scrollen** – der Scroll-Balken springt nicht mehr, auch bei sehr großen Bibliotheken.
3. **Titel und Alben von der Zufallswiedergabe ausschließen** – dauerhaft, jederzeit umkehrbar.
4. **Cover über das Bearbeitungsfenster schreiben** – „Bilder: erwartet 0, gelesen 1“ ist behoben.

---

## 1. Scrollposition

**Ursache (Code):** `SectionHost` (`Views/MainWindow.swift`) tauscht Übersicht und Detailansicht gegeneinander aus.
Beim Öffnen eines Albums wurde die Albenübersicht samt Scrollbereich verworfen und beim Zurückkehren neu
aufgebaut – ganz oben. Sortierung, Filter, Suchbegriff und Bereich lagen schon im `AppModel` und blieben erhalten,
nur die Position nicht.

**Welche Wege in eine Detailansicht es gibt** (alle berücksichtigt): Klick auf ein Album, einen Interpreten, ein
Genre oder eine Playlist; „Album öffnen“ / „Interpret öffnen“ aus dem Kontextmenü eines Titels oder Albums und aus
dem Player (wechselt den Bereich); Duplikate und Verlauf; Wechsel zwischen den Bereichen. In der **Titelübersicht**
öffnet ein einfacher Klick keine Detailansicht (Klick wählt aus, Doppelklick spielt ab) – daran wurde nichts
geändert.

**Lösung:** Für jede Ansicht (Bereich + Ziel) merkt sich die App laufend
- den obersten sichtbaren Eintrag unter den festen Leisten (über seine **stabile ID**: Titel-`uid`, Albumschlüssel …)
  samt Abstand zu dieser Linie,
- zusätzlich den Abstand vom Anfang (Rückfall, falls der Eintrag nicht mehr in der Liste ist).

Beim Zurückkehren wird der Eintrag wieder genau an dieselbe Stelle gebracht. Weil der Eintrag maßgeblich ist und
nicht ein Pixelwert, stimmt das auch, wenn sich die **Fenstergröße** (und damit die Spaltenzahl) in der Zwischenzeit
geändert hat. Kommen kurz nach der Rückkehr noch Daten aus der Hintergrundberechnung (Sortieren, Filtern,
Neueinlesen), wird die Position bis zu zwei Sekunden lang nachgeführt – **asynchrone Aktualisierungen überschreiben
die Wiederherstellung nicht**. Scrollt oder klickt man selbst, endet das Nachführen sofort.

Dateien: `Views/Library/LibraryScrollMemory.swift` (neu), `Views/Scaffold.swift`, `Views/MainWindow.swift`.

## 2. Scrollen bei großen Bibliotheken

**Ursachen (Code):**
- Listen und Raster lagen in `LazyVStack`/`LazyVGrid`. Diese **schätzen** die Höhe noch nicht gezeichneter Einträge
  und korrigieren sie beim Scrollen. Mit Abschnittsüberschriften (Sortierung „Hinzugefügt“ oder Jahr) und
  unterschiedlich hohen Kacheln (Beschriftung mit oder ohne zweite Zeile) änderte sich die Gesamthöhe laufend –
  wächst sie, springt der Balken nach oben.
- Bei jeder Änderung an Wiedergabe oder Bibliothek (Play/Pause, Titelwechsel, gezählte Wiedergabe, Favorit,
  Auswahl, Einlese-Fortschritt) wurde die ganze Liste neu ausgewertet – mit mehreren Durchläufen über **alle**
  Einträge (Kennungen hashen und kopieren, 10.000 Elemente für `ForEach` aufbauen und abgleichen).
- Je Zeile ein `GeometryReader` für den Auswahlrahmen.

**Geprüft und nicht die Ursache:** Beim Scrollen gibt es keine Datenbankabfragen und kein Neusortieren (das läuft
im Hintergrund und nur bei Änderungen); Cover werden im Hintergrund dekodiert und zwischengespeichert; die IDs der
Einträge sind stabil.

**Lösung:** Ein eigener Container (`Views/Library/VirtualCollection.swift`) mit **exakt berechneter Geometrie**
(`MLCore/Library/VirtualLayout.swift`):
- Lage jedes Eintrags und jeder Überschrift steht vorab fest → **konstante Gesamthöhe**, korrekte Größe und Lage
  des Scroll-Balkens, keine Sprünge.
- Gezeichnet wird nur, was sichtbar ist (plus etwa eine Drittel-Bildschirmhöhe Puffer); neu ausgewertet wird der
  Container beim Scrollen nur etwa alle Sechstel-Bildschirmhöhe – und dabei werden nur die neu sichtbaren Einträge
  aufgebaut. Die Liste darüber (Titel-, Albenliste) wird beim Scrollen gar nicht neu ausgewertet.
- Die Abschnittsanzeige („Hinzugefügt“, Jahr) beobachtet nur noch die kleine Kapsel. Bis 2.6 wurde bei jedem
  Abschnittswechsel beim Scrollen das ganze Gerüst samt Liste neu ausgewertet.
- Jede Aktualisierung kostet nur so viel, wie sichtbar ist; die Einträge der Titelliste werden im Hintergrund
  gebildet; teure Vergleiche über alle Einträge laufen nur noch, wenn eine Auswahl besteht.
- Auswahlrahmen und Abschnittsanzeige rechnen mit derselben Geometrie (kein `GeometryReader` je Zeile mehr) – der
  Auswahlrahmen erfasst jetzt auch Einträge, die beim Mitscrollen noch nicht gezeichnet waren.

Zeilen, Kacheln, Kontextmenüs, Auswahl, Ziehen & Ablegen, Sortierungen, Cover und Informationen sind
unverändert. Kleine sichtbare Änderung: Die Beschriftung unter Kacheln hat jetzt eine feste Höhe – fehlte bisher
in einer ganzen Rasterzeile die zweite Zeile (z. B. Album ohne Interpret), bleibt ihr Platz nun frei. Cover Flow
war nicht betroffen.

Gilt für Titel, Alben, Interpreten, Genres, Playlists und Favoriten in Raster, kompaktem Raster, Liste und
Detailliste sowie für die Titellisten der Detailansichten (Album, Playlist …).

**Gemessen (10.000 Titel, Vergleich 2.6 ↔ 2.7 auf denselben virtuellen Rechnern):** Schwankung der Inhaltshöhe beim
Durchscrollen 2.6 bis 224.000 pt → 2.7 **0 pt**; Ansicht wechseln auf Apple Silicon meist 30–60 % schneller;
Scrollschritt insgesamt etwa gleich (in Rastern und Listen auf Apple Silicon teils 10–50 % langsamer, Detaillisten
gleich oder schneller); Bereich wechseln langsamer (im Mittel 0,1–0,6 s). Die Rechner haben keine
Grafikbeschleunigung und streuen stark; auf echter Hardware nicht gemessen. Einzelheiten: [STATUS.md](STATUS.md).

## 3. Ausschluss von der Zufallswiedergabe

**Bedienung** (Rechtsklick, auch bei Mehrfachauswahl):
- Titel: **„Von Zufallswiedergabe ausschließen“** bzw. **„In Zufallswiedergabe aufnehmen“**. Ist ein Titel nur über
  sein Album ausgeschlossen, heißt der Eintrag „Album in Zufallswiedergabe aufnehmen“.
- Alben: **„Album von Zufallswiedergabe ausschließen“** bzw. **„Album in Zufallswiedergabe aufnehmen“** – gilt für
  alle Titel des Albums, auch für später hinzukommende.
- Jede Änderung zeigt eine kurze Meldung mit **Rückgängig**.

**Kennzeichnung (dezent):** durchgestrichenes Zufallssymbol – in Titelzeilen vor der Spieldauer, in der
Detailliste und in Listen neben dem Namen, auf Kacheln oben rechts auf dem Cover; in der Albumansicht zusätzlich
„Bei Zufallswiedergabe übergangen“ in der Infozeile. Ein Tooltip erklärt das Symbol.

**Wo die Regel greift:** zentral in der Warteschlange (`MLCore/Playback/PlayQueue.swift`) – für alle Wege der
Zufallswiedergabe: „Mischen“ in Übersichten, Alben, Playlists, Interpreten und Genres, die Zufallstaste im Mini-
und großen Player, Menü und Kontrollzentrum, „Alben mischen“ (Zufall nach Alben) und „Wiederholen“ mit Zufall
(jeder neue Durchgang). Ausgeschlossene Titel bleiben Teil der Warteschlange – ohne Zufall spielen sie wie gewohnt.

**Nicht betroffen:** normale Wiedergabe, Albumwiedergabe, Playlists, Doppelklick auf einen Titel, „Als Nächstes
spielen“, „Zur Warteschlange“, Klick in der Warteschlange, Suche und Bibliotheksnavigation. Ausgeschlossene Titel
verschwinden nicht aus der Bibliothek.

**Sonderfälle:**
| Situation | Verhalten |
|---|---|
| Laufender Titel wird ausgeschlossen | spielt zu Ende (Meldung „… der laufende Titel spielt zu Ende“), danach greift die Regel |
| Album des laufenden Titels wird ausgeschlossen | ebenso; die übrigen Titel des Albums fallen aus der kommenden Folge |
| Ausschluss wird während der Zufallswiedergabe aufgehoben | der Titel wird an zufälliger Stelle in die noch kommende Folge gemischt (bei Zufall nach Alben: zu seinem Album bzw. als ganzes Album zwischen zwei Alben) |
| Alle Titel einer Auswahl sind ausgeschlossen | Meldung statt Wiedergabe – nichts wird stillschweigend gespielt |
| Zufall wird eingeschaltet, nur der laufende Titel ist zulässig | er spielt zu Ende, Hinweis „Alle weiteren Titel sind … ausgeschlossen“ |
| „Wiederholen“ + Zufall, alles ausgeschlossen | Wiedergabe endet mit Hinweis |
| Album bekommt neue Titel | sind automatisch ausgeschlossen (Ausschluss hängt am Album) |
| Titel neu eingelesen, Metadaten geändert, Datei verschoben | Titel-Ausschluss bleibt (dauerhafte `uid`) |
| Albumname oder Albuminterpret geändert | das Album hat damit einen neuen Albumschlüssel – der Album-Ausschluss gilt (wie bei Lieblingsalben) für den alten Schlüssel; einzeln ausgeschlossene Titel bleiben ausgeschlossen |
| Titel wird aus der Bibliothek gelöscht | sein Ausschluss wird mit gelöscht |

**Speicherung:** zwei neue Tabellen in der Bibliotheksdatenbank (`shuffle_excluded_tracks`,
`shuffle_excluded_albums`). Bestehende Tabellen werden nicht verändert; Version 2.6 öffnet die Datenbank weiterhin.
Vor dem ersten Anlegen der Tabellen sichert die App die vorhandene Datenbank einmalig neben das Original
(`~/Library/Application Support/Music Library/Library-vor-2.7.sqlite`). Ausschlüsse bleiben nach Neustart, erneutem Einlesen, Änderung der Sortierung und Wechsel der
Ansichten erhalten. Musikdateien und ihre Metadaten werden dafür nicht verändert.

Dateien: `MLCore/Playback/PlayQueue.swift`, `MLCore/Playback/ShuffleExclusions.swift` (neu), `MLStore/Schema.swift`,
`MLStore/LibraryStore.swift`, `App/AppModel.swift`, `App/ShuffleExclusionActions.swift` (neu),
`Audio/PlayerService.swift`, `Views/Library/ShuffleExclusionUI.swift` (neu), Kontextmenüs in `Views/TrackList.swift`
und `Views/Library/SectionCollections.swift`, Kennzeichnung in Zeilen und Kacheln.

## 4. Cover über das Bearbeitungsfenster

**Fehler:** „Die Änderungen konnten nicht geschrieben werden … Bilder: erwartet 0, gelesen 1“ beim Hinzufügen oder
Ersetzen eines Covers (die Originaldatei blieb dank der Sicherheitsprüfung unverändert).

**Ursache (Code):** Das Bearbeitungsfenster übergibt neue Bilder über `TagEdit.pictures = .replaceAll(…)`; die
Textwerte (`TagEdit.values`) enthalten keine Bilder. Geschrieben wurde korrekt das Bild aus `.replaceAll`, die
Prüfung nach dem Schreiben (`TagFile.expectedValues`) berechnete die erwarteten Bilder aber aus `values.pictures` –
also 0. Die Kopie wurde deshalb verworfen. Das betraf **jedes** neue oder ersetzte Cover in allen Formaten, auch
„Für alle Titel des Albums übernehmen“; Entfernen funktionierte. Die bisherigen Tests setzten beide Felder immer
gleich und konnten den Fehler nicht sehen. Mit ID3v2.2 (Hinweis im Fenster) hat der Fehler nichts zu tun – solche
Dateien werden beim Schreiben wie bisher als ID3v2.3 gespeichert (TagLib kann v2.2 nur lesen).

**Lösung:** Die Prüfung erwartet genau die Bilder, die geschrieben werden. Die Sicherheitsprüfung bleibt vollständig
aktiv (Sicherung, Kopie, Gegenlesen aller Felder und Bilder, Prüfsumme der Audiodaten, Rückgängig).

Datei: `MLTags/TagFile.swift`.

---

## Tests (neu)

| Datei | Inhalt |
|---|---|
| `Tests/MLTagsTests/CoverWriteRegressionTests.swift` | Cover wie im Bearbeitungsfenster schreiben: MP3 (ID3v2.3/2.4), FLAC, M4A, Ogg, AIFF, Titel + Cover, „Für alle Titel des Albums“, Entfernen, **ID3v2.2-Datei** (neue Testdatei mit `PIC`-Rahmen) inkl. Rückgängig |
| `Tests/MLCoreTests/ShuffleExclusionTests.swift` | Zufallsfolge nur aus zulässigen Titeln (auch 10.000 Titel mit 100 Titeln und 20 Alben ausgeschlossen), angeklickter Titel, alles ausgeschlossen, ohne Zufall, Ausschluss/Aufheben während der Wiedergabe, Als Nächstes, Warteschlange, Klick in der Warteschlange, Wiederholen, Entfernen, Verschieben, Zufall nach Alben, Speichern und Laden (auch alter Stand) |
| `Tests/MLStoreTests/ShuffleExclusionStoreTests.swift` | Speichern, Aufheben, dauerhaft nach Neustart, bleibt bei neu Einlesen/Metadaten/Verschieben, Löschen, **Upgrade von 2.6 mit Sicherung**, neue Datenbank ohne Sicherung |
| `Tests/MLCoreTests/VirtualLayoutTests.swift` | Geometrie: Listen, Raster, Abschnitte, Durchscrollen von 10.000 Einträgen (jeder Eintrag an der berechneten Stelle, Gesamthöhe konstant), erster sichtbarer Eintrag |
| `Tests/MusicLibraryTests/V27AppTests.swift` | Zusammenspiel App-Modell ↔ Player ↔ Warteschlange (Demo-Modus), Kennzeichnung, Meldungen, feste Höhen, Auswahlrahmen-Geometrie |
| `scripts/upgrade_test.sh` (Abnahme) | zusätzlich: Sicherung `Library-vor-2.7.sqlite` = Stand der alten Version; Ausschlüsse (ein Titel, ein Album) überstehen Neustart und den Rückweg zur alten Version |
| Vorschaubilder | neu: `60-zufall-ausgeschlossen-*` (Titelliste, Detailliste, Alben-Raster, Alben-Liste, Albumansicht) |

Messlauf (`--benchmark`) zusätzlich: „Inhaltshöhe schwankt [pt]“ beim Durchscrollen mit Sortierung „Hinzugefügt“
(Titel-Liste und -Raster, Alben-Raster, -Liste, -Detailliste) und „Scrollposition … Abweichung [pt]“ (Album öffnen und
zurück; Titel → „Album öffnen“ → zurück; Fenstergröße ändern, während das Album offen ist).

Ergebnisse: siehe [STATUS.md](STATUS.md).

## Prüfung von Hand (Checkliste, ca. 10 Minuten)

Automatisch geprüft ist viel (siehe STATUS.md), **von Hand bedient wurde die App nicht** – diese Punkte lohnen
einen kurzen Blick nach der Installation:

1. **Alben** (Raster): weit nach unten scrollen → Album anklicken → Zurück (⌘[ oder Pfeil) → man steht wieder an
   derselben Stelle. Dasselbe mit Interpreten, Genres und Playlists.
2. **Titel**: weit scrollen → Rechtsklick auf einen Titel → „Album öffnen“ → oben auf „Titel“ → gleiche Stelle.
3. Während ein Album offen ist, das **Fenster schmaler ziehen** → Zurück → der zuvor oberste Eintrag ist wieder oben.
4. **Scroll-Balken**: Sortierung „Hinzugefügt“ wählen, zügig durch Titel und Alben scrollen – der Balken wandert
   gleichmäßig und springt nicht. Am Balken ziehen: Inhalt folgt ohne Sprünge.
5. **Auswahlrahmen**: auf freier Fläche einen Rahmen über mehrere Kacheln aufziehen, auch nach unten mitscrollen.
6. Rechtsklick auf einen Titel → **„Von Zufallswiedergabe ausschließen“** → Symbol (durchgestrichenes Zufallszeichen)
   erscheint, Meldung mit „Rückgängig“. Rechtsklick auf ein Album → „Album von Zufallswiedergabe ausschließen“ →
   Symbol auf der Kachel, in der Albumansicht „Bei Zufallswiedergabe übergangen“.
7. **„Mischen“** in Titel oder Alben → ausgeschlossene Titel kommen in der Warteschlange (rechte Seitenleiste) nicht
   vor. Doppelklick auf einen ausgeschlossenen Titel spielt ihn trotzdem.
8. **Cover**: Titel → „Informationen bearbeiten …“ → Reiter Cover → Bild hineinziehen oder „Ersetzen …“ → Sichern →
   keine Fehlermeldung, Cover ist in der Datei (z. B. im Finder-Vorschaubild).
