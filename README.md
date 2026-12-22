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
| Pfeiltasten, Leertaste | Navigieren, Großansicht |
| P | Bild auswählen und weiter |
| X | Auswahl am aktuellen Bild umschalten |
| S | Zwischen allen Bildern und der Auswahl wechseln |
| H | Bild aussortieren |
| J | Bücher des Ordners |
| M, C | Für den Vergleich markieren, Vergleich öffnen |
| E | Ausgewählte Originale in einen neuen Ordner kopieren |
| ⌘K | Alle Befehle |

## Bilder aus der Fotos-App

Der Import kopiert die Bilder eines Albums nach `Bilder/Bildauswahl/<Albumname>` und öffnet den Ordner. Den Zielordner kannst du im Import-Fenster ändern. Bearbeitete Fotos kommen in der bearbeiteten Fassung, Videos werden übersprungen. Die Mediathek wird nur gelesen. Ein erneuter Import desselben Albums holt nur neue und geänderte Bilder, Kopien von inzwischen entfernten Bildern bleiben im Ordner.

Statt eines Albums kannst du auch einzelne Bilder aus der ganzen Mediathek wählen. Sie sammeln sich im Ordner `Einzelne Bilder`, weitere Bilder kommen einfach dazu. Hast du einen eigenen Zielordner festgelegt, landen alle Bilder direkt darin, ohne Unterordner.

## KI und Datenschutz

Apple Vision und Modelle über LM Studio laufen auf dem Mac. Wählst du OpenAI oder Anthropic, schickt die App verkleinerte Bildvorschauen und beim Buchvergleich das Buchziel an diesen Anbieter. API-Schlüssel liegen im macOS-Schlüsselbund.

## Herkunft und Lizenz

Bildauswahl basiert auf dem Quellcode von [Blitzbild](https://github.com/cmagnussen/blitzbild-app) (Version 3.0.0, Commit `2fce6e3`), veröffentlicht unter der [MIT-Lizenz](LICENSE). Es ist ein unabhängiges Projekt, stammt nicht von den Blitzbild-Machern und wird nicht von ihnen empfohlen.
