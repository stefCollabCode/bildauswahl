# Bildauswahl

Mac-App, um einen Ordner mit Fotos per Tastatur zu sichten, die besten auszuwählen und ähnliche Aufnahmen zu vergleichen. Läuft ab macOS 14 auf Apple Silicon und Intel.

## Bauen und starten

Du brauchst Apples Command Line Tools oder Xcode mit dem macOS-15-SDK oder neuer.

```sh
xcode-select --install  # einmalig, falls die Entwicklerwerkzeuge fehlen
./build.sh
open "build/Bildauswahl.app"
```

Für die dauerhafte Installation ziehst du die fertige App in den Ordner „Programme“.

## Die wichtigsten Tasten

| Taste | Wirkung |
|---|---|
| ⌘O | Fotoordner öffnen |
| ⇧⌘O | Album oder einzelne Fotos aus der Fotos-App importieren |
| 1, 2, 3 | Alle Fotos, Auswahl, Aussortierte |
| Pfeiltasten, Leertaste | Navigieren, Großansicht |
| I | Informationen ein- oder ausblenden |
| P | Foto auswählen und weiter |
| X | Auswahl am aktuellen Foto umschalten |
| S | Zwischen allen Fotos und der Auswahl wechseln |
| ⌘A, ⇧⌘A | Alle Fotos auswählen, Auswahl aufheben |
| T | Fotos nach Aufnahmetagen auswählen |
| A | Nach Aufnahmedatum sortieren |
| ⌥⌘A | Vorherige Auswahl wiederherstellen, auch nach einem Neustart |
| Eingabetaste | Foto bearbeiten |
| ⇧⌘C, ⇧⌘V | Änderungen kopieren, in ein anderes Foto einsetzen |
| H, Z | Foto aussortieren, zurückholen |
| ⌥←, ⌥→ | Foto in der Auswahl nach vorn oder hinten schieben |
| O | Orte auf den Fotos ein- oder ausblenden |
| J | Neues Fotobuch |
| M, C | Für den Vergleich markieren, Vergleich öffnen |
| E oder ⌘E | Auswahl in einen neuen Ordner kopieren |
| ⌘F | Fotos suchen |
| ⌘K | Alle Befehle |

## Eigene Reihenfolge

Unter „Ausgewählt“ ziehst du die Fotos mit der Maus an die gewünschte Stelle. Die Nummer auf jedem Foto zeigt seine Position. Beim Exportieren wählst du Ort und Namen des neuen Ordners, die Kopien heißen dort `0001 – …`, `0002 – …` und behalten so deine Reihenfolge. Ein Balken zeigt, wie viele Fotos schon fertig sind. Mit „Abbrechen“ hörst du auf, dann bleibt kein halber Ordner zurück. Die Originale bleiben unverändert.

Mit „Ort ins Foto schreiben“ im Export-Fenster steht der Aufnahmeort unten rechts in den Kopien, bei Fotos aus dem Ausland mit Land. Die Schrift entspricht Größe 10, wenn die lange Seite des Fotos 20 cm misst. Mit dem Knopf „Orte“ in der oberen Leiste oder der Taste O siehst du die Orte schon vorher auf den Fotos. Anzeige und Häkchen gehören zusammen: Was du siehst, steht auch in den Kopien. In kleinen Vorschauen ist die Schrift zur besseren Lesbarkeit größer, die Großansicht zeigt das richtige Verhältnis. Fotos ohne gespeicherten Ort bleiben ohne Text. Hast du Orte erst in der Fotos-App ergänzt, importiere die Fotos noch einmal, damit die App sie kennt.

## Suchen

Das Suchfeld oben rechts filtert die Fotos des geöffneten Ordners nach Dateiname und Ort, zum Beispiel „Bergen“ oder „Norwegen“. Orte findet es nur, wenn die App sie schon einmal ermittelt hat, etwa mit dem Knopf „Orte“. Passt der Name eines anderen Ordners oder eines Fotobuchs, erscheint er darüber zum Anklicken. ⌘A wählt beim Suchen nur die gefundenen Fotos aus.

## Fotobuch gestalten

Links stehen erst deine Fotos, dann die Auswahl, darunter die Fotobücher. Sie funktionieren wie Alben: Mit „Neu …“ legst du ein Buch an, mit der rechten Maustaste und „Zu Fotobuch hinzufügen“ kommen Fotos hinein, auch aus verschiedenen Ordnern. Fotoordner benennst du mit der rechten Maustaste um, auf Wunsch gleich auch im Finder. Nimm dafür die App, denn wenn du Ordner im Finder umbenennst, finden die Fotobücher ihre Fotos nicht mehr. Beim ersten Öffnen verteilt die App die Fotos auf Buchseiten und zeigt sie wie im aufgeschlagenen Buch. Danach bleibt deine Anordnung, neue Fotos findest du rechts im Tab „Fotos“ unter „Nicht platziert“. Von dort ziehst du sie auf die Seiten. Unter „Alle“ stehen auch die schon verwendeten Fotos mit ihrer Seitenzahl; ziehst du eins davon auf ein anderes Feld, tauschen die beiden den Platz. Der Vorschlag zeigt die Fotos ganz. Klicke auf eine Seite, um im Tab „Layout“ eine von 16 Vorlagen mit 1 bis 4 Fotos zu wählen, randlos, mit Rand oder unbeschnitten. Schneidet eine Vorlage Fotos an, holst du sie mit „Ganz zeigen“ zurück, für eine Seite oder das ganze Buch. Klicke auf ein Foto, um den Ausschnitt zu verschieben oder zu vergrößern. Fotos tauschst du, indem du eins auf das andere ziehst. Alles wird automatisch gespeichert, für jedes Buch einzeln.

Ganz oben gestaltest du das Cover: ein Foto vorne, ein Foto über das ganze Cover, ein Foto mit Rand oder nur einen Titel, dazu Untertitel, Rückseite, Farbe und Buchrücken. Die Breite des Buchrückens richtet sich nach der Seitenzahl (Maße von myposter für das Hardcover mit Standardpapier).

Mit „Orte“ steht der Aufnahmeort in Schriftgröße 10 unter jedem Foto, bei randlosen Fotos unten rechts darin. Ein gelbes Dreieck warnt vor Fotos, die für ihre Größe zu wenig Bildpunkte haben.

Oben in der Leiste legst du die Anzahl der Seiten fest, beim Anlegen eines Buchs auch gleich im Fenster. Du kannst leere Seiten anhängen, ohne dass sich etwas verschiebt, oder alle Fotos auf genau so viele Seiten verteilen lassen.

„Seiten exportieren“ speichert jede Seite als JPG-Datei mit 300 dpi: `Seite 001.jpg`, `Seite 002.jpg` und so weiter. Bei myposter legst du jedes davon über die ganze Seite. Gibt es ein Cover, liegt es als `Cover.jpg` dabei: Rückseite, Buchrücken und Vorderseite in einem Bild, das du über das ganze Cover legst. Bisher gibt es das Format A4 quer von myposter im Digitaldruck (27,3 × 21,1 cm, davon werden rundherum 3 mm abgeschnitten). Weitere Formate lassen sich in `BookPages.swift` ergänzen.

## Fotos bearbeiten

Die Bearbeitung ist aufgebaut wie in Apples Fotos-App: oben „Anpassen“, „Filter“ und „Zuschneiden“, rechts die Regler. „Fertig“ oder die Eingabetaste sichert, Esc bricht ab, M zeigt das Original, solange du die Taste hältst, A, F und C wechseln den Bereich. Der Zauberstab stellt die Regler automatisch ein, noch ein Klick stellt sie zurück.

Die Originaldateien bleiben unverändert. Auch der Ausschnitt lässt sich jederzeit ändern: Beim Zuschneiden, Begradigen und Kippen siehst du das ganze Foto und ziehst den Rahmen darauf, wohin du willst. Die App speichert nur die Einstellungen (unter `~/Library/Application Support`) und rechnet sie beim Exportieren in die Kopien ein. Bearbeitete JPEG-, HEIC-, PNG- und TIFF-Fotos behalten ihr Format, andere Formate wie RAW werden zu JPEG. Bewertungen mit KI beziehen sich auf das Original.

## Fotos aus der Fotos-App

Der Import kopiert die Fotos eines Albums nach `Bilder/Bildauswahl/<Albumname>` und öffnet den Ordner. Den Zielordner kannst du im Import-Fenster ändern. Bearbeitete Fotos kommen in der bearbeiteten Fassung, Videos werden übersprungen. Die Mediathek wird nur gelesen. Ein erneuter Import desselben Albums holt nur neue und geänderte Fotos, Kopien von inzwischen entfernten Fotos bleiben im Ordner.

Statt eines Albums kannst du auch einzelne Fotos aus der ganzen Mediathek wählen oder mit „Zeitraum wählen …“ alle Fotos zwischen zwei Daten suchen und daraus auswählen. Sie sammeln sich im Ordner `Einzelne Fotos`, weitere Fotos kommen einfach dazu. Hast du einen eigenen Zielordner festgelegt, landen alle Fotos direkt darin, ohne Unterordner.

## KI und Datenschutz

Apple Vision und Modelle über LM Studio laufen auf dem Mac. Wählst du OpenAI oder Anthropic, schickt die App verkleinerte Fotovorschauen und beim Buchvergleich das Buchziel an diesen Anbieter. API-Schlüssel liegen im macOS-Schlüsselbund. Zeigst du Orte an oder schreibst sie beim Export ins Foto, fragt die App die Ortsnamen bei Apple ab und schickt dafür gerundete Koordinaten, keine Fotos. Gefundene Orte merkt sie sich unter `~/Library/Application Support`.

## Herkunft und Lizenz

Bildauswahl basiert auf dem Quellcode von [Blitzbild](https://github.com/cmagnussen/blitzbild-app) (Version 3.0.0, Commit `2fce6e3`), veröffentlicht unter der [MIT-Lizenz](LICENSE). Es ist ein unabhängiges Projekt, stammt nicht von den Blitzbild-Machern und wird nicht von ihnen empfohlen.
