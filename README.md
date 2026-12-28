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
| ⌘O | Bildordner öffnen |
| ⇧⌘O | Album oder einzelne Bilder aus der Fotos-App importieren |
| 1, 2, 3 | Alle Bilder, Auswahl, Aussortierte |
| Pfeiltasten, Leertaste | Navigieren, Großansicht |
| I | Informationen ein- oder ausblenden |
| P | Bild auswählen und weiter |
| X | Auswahl am aktuellen Bild umschalten |
| S | Zwischen allen Bildern und der Auswahl wechseln |
| ⌘A, ⇧⌘A | Alle Bilder auswählen, Auswahl aufheben |
| T | Bilder nach Aufnahmetagen auswählen |
| A | Nach Aufnahmedatum sortieren |
| ⌥⌘A | Vorherige Auswahl wiederherstellen |
| Eingabetaste | Bild bearbeiten |
| ⇧⌘C, ⇧⌘V | Änderungen kopieren, in ein anderes Bild einsetzen |
| H, Z | Bild aussortieren, zurückholen |
| ⌥←, ⌥→ | Bild in der Auswahl nach vorn oder hinten schieben |
| O | Orte auf den Bildern ein- oder ausblenden |
| J | Neues Fotobuch |
| M, C | Für den Vergleich markieren, Vergleich öffnen |
| E oder ⌘E | Auswahl in einen neuen Ordner kopieren |
| ⌘K | Alle Befehle |

## Eigene Reihenfolge

Unter „Ausgewählt“ ziehst du die Bilder mit der Maus an die gewünschte Stelle. Die Nummer auf jedem Bild zeigt seine Position. Beim Exportieren wählst du Ort und Namen des neuen Ordners, die Kopien heißen dort `0001 – …`, `0002 – …` und behalten so deine Reihenfolge. Ein Balken zeigt, wie viele Bilder schon fertig sind. Mit „Abbrechen“ hörst du auf, dann bleibt kein halber Ordner zurück. Die Originale bleiben unverändert.

Mit „Ort ins Bild schreiben“ im Export-Fenster steht der Aufnahmeort unten rechts in den Kopien, bei Bildern aus dem Ausland mit Land. Die Schrift entspricht Größe 10, wenn die lange Bildseite 20 cm misst. Mit dem Knopf „Orte“ in der oberen Leiste oder der Taste O siehst du die Orte schon vorher auf den Bildern. Anzeige und Häkchen gehören zusammen: Was du siehst, steht auch in den Kopien. In kleinen Vorschauen ist die Schrift zur besseren Lesbarkeit größer, die Großansicht zeigt das richtige Verhältnis. Bilder ohne gespeicherten Ort bleiben ohne Text. Hast du Orte erst in der Fotos-App ergänzt, importiere die Bilder noch einmal, damit die App sie kennt.

## Fotobuch gestalten

Links stehen erst deine Fotos, dann die Auswahl, darunter die Fotobücher. Sie funktionieren wie Alben: Mit „Neu …“ legst du ein Buch an, mit der rechten Maustaste und „Zu Fotobuch hinzufügen“ kommen Bilder hinein, auch aus verschiedenen Ordnern. Beim ersten Öffnen verteilt die App die Bilder auf Buchseiten und zeigt sie wie im aufgeschlagenen Buch. Danach bleibt deine Anordnung, neue Bilder warten unten in der Leiste. Klicke auf eine Seite, um eine von 16 Vorlagen mit 1 bis 4 Bildern zu wählen, randlos, mit Rand oder unbeschnitten. Klicke auf ein Bild, um den Ausschnitt zu verschieben oder zu vergrößern. Bilder tauschst du, indem du eins auf das andere ziehst. Alles wird automatisch gespeichert, für jedes Buch einzeln.

Mit „Orte“ steht der Aufnahmeort in Schriftgröße 10 unter jedem Bild, bei randlosen Bildern unten rechts darin. Ein gelbes Dreieck warnt vor Bildern, die für ihre Größe zu wenig Bildpunkte haben.

„Seiten exportieren“ speichert jede Seite als Bild mit 300 dpi: `Seite 001.jpg`, `Seite 002.jpg` und so weiter. Bei myposter legst du jedes davon über die ganze Seite. Bisher gibt es das Format A4 quer von myposter im Digitaldruck (27,3 × 21,1 cm, davon werden rundherum 3 mm abgeschnitten). Weitere Formate lassen sich in `BookPages.swift` ergänzen.

## Bilder bearbeiten

Die Bearbeitung ist aufgebaut wie in Apples Fotos-App: oben „Anpassen“, „Filter“ und „Zuschneiden“, rechts die Regler. „Fertig“ oder die Eingabetaste sichert, Esc bricht ab, M zeigt das Original, solange du die Taste hältst, A, F und C wechseln den Bereich. Der Zauberstab stellt die Regler automatisch ein, noch ein Klick stellt sie zurück.

Die Originaldateien bleiben unverändert. Die App speichert nur die Einstellungen (unter `~/Library/Application Support`) und rechnet sie beim Exportieren in die Kopien ein. Bearbeitete JPEG-, HEIC-, PNG- und TIFF-Bilder behalten ihr Format, andere Formate wie RAW werden zu JPEG. Bewertungen mit KI beziehen sich auf das Original.

## Bilder aus der Fotos-App

Der Import kopiert die Bilder eines Albums nach `Bilder/Bildauswahl/<Albumname>` und öffnet den Ordner. Den Zielordner kannst du im Import-Fenster ändern. Bearbeitete Fotos kommen in der bearbeiteten Fassung, Videos werden übersprungen. Die Mediathek wird nur gelesen. Ein erneuter Import desselben Albums holt nur neue und geänderte Bilder, Kopien von inzwischen entfernten Bildern bleiben im Ordner.

Statt eines Albums kannst du auch einzelne Bilder aus der ganzen Mediathek wählen oder mit „Zeitraum wählen …“ alle Bilder zwischen zwei Daten suchen und daraus auswählen. Sie sammeln sich im Ordner `Einzelne Bilder`, weitere Bilder kommen einfach dazu. Hast du einen eigenen Zielordner festgelegt, landen alle Bilder direkt darin, ohne Unterordner.

## KI und Datenschutz

Apple Vision und Modelle über LM Studio laufen auf dem Mac. Wählst du OpenAI oder Anthropic, schickt die App verkleinerte Bildvorschauen und beim Buchvergleich das Buchziel an diesen Anbieter. API-Schlüssel liegen im macOS-Schlüsselbund. Zeigst du Orte an oder schreibst sie beim Export ins Bild, fragt die App die Ortsnamen bei Apple ab und schickt dafür gerundete Koordinaten, keine Bilder. Gefundene Orte merkt sie sich unter `~/Library/Application Support`.

## Herkunft und Lizenz

Bildauswahl basiert auf dem Quellcode von [Blitzbild](https://github.com/cmagnussen/blitzbild-app) (Version 3.0.0, Commit `2fce6e3`), veröffentlicht unter der [MIT-Lizenz](LICENSE). Es ist ein unabhängiges Projekt, stammt nicht von den Blitzbild-Machern und wird nicht von ihnen empfohlen.
