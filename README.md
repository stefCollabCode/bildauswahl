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

Unter „Ausgewählt“ ziehst du die Fotos mit der Maus an die gewünschte Stelle. Die Nummer auf jedem Foto zeigt seine Position. Mit „Sortieren“ ordnest du dort alle Fotos auf einmal nach Dateiname, Aufnahmedatum oder Bewertung. Das ist dann ihre Reihenfolge, auch in einem neuen Fotobuch, und ⌥⌘A holt die vorige zurück. Im Fotobuch selbst bietet „Neuer Vorschlag“ an, die Fotos nach Aufnahmedatum oder wie unter „Ausgewählt“ zu ordnen. Beim Exportieren wählst du Ort und Namen des neuen Ordners, die Kopien heißen dort `0001 – …`, `0002 – …` und behalten so deine Reihenfolge. Ein Balken zeigt, wie viele Fotos schon fertig sind. Mit „Abbrechen“ hörst du auf, dann bleibt kein halber Ordner zurück. Die Originale bleiben unverändert.

Mit „Ort ins Foto schreiben“ im Export-Fenster steht der Aufnahmeort unten rechts in den Kopien, bei Fotos aus dem Ausland mit Land. Die Schrift entspricht Größe 10, wenn die lange Seite des Fotos 20 cm misst. Mit dem Knopf „Orte“ in der oberen Leiste oder der Taste O siehst du die Orte schon vorher auf den Fotos. Anzeige und Häkchen gehören zusammen: Was du siehst, steht auch in den Kopien. In kleinen Vorschauen ist die Schrift zur besseren Lesbarkeit größer, die Großansicht zeigt das richtige Verhältnis. Fotos ohne gespeicherten Ort bleiben ohne Text. Hast du Orte erst in der Fotos-App ergänzt, importiere die Fotos noch einmal, damit die App sie kennt.

## Suchen

Fehlen einem Foto Ort oder Aufnahmedatum, klicke es mit der rechten Maustaste an und wähle „Ort und Datum festlegen …“. Das geht in der Fotoübersicht und im Fotobuch. Du tippst den Ort ein, wählst das Datum oder übernimmst beides vom Foto davor oder danach. Die Angaben gelten überall in der App: beim Sortieren, in der Suche, im Fotobuch und für den Ortsnamen beim Export. Die Fotodatei selbst bleibt unverändert.

Das Suchfeld oben rechts filtert die Fotos des geöffneten Ordners nach Dateiname und Ort, zum Beispiel „Bergen“ oder „Norwegen“. Orte findet es nur, wenn die App sie schon einmal ermittelt hat, etwa mit dem Knopf „Orte“. Passt der Name eines anderen Ordners oder eines Fotobuchs, erscheint er darüber zum Anklicken. ⌘A wählt beim Suchen nur die gefundenen Fotos aus.

## Fotobuch gestalten

Links stehen deine **Projekte**, zum Beispiel eines je Reise. Ein Projekt fasst Fotoordner, Karten und Fotobücher zusammen. Klickst du auf seinen Namen, klappt es auf, und die App öffnet seinen zuletzt benutzten Fotoordner. „Alle Fotos“, „Ausgewählt“ und „Aussortiert“ gelten immer nur für den geöffneten Ordner; hat ein Projekt keinen, sind auch keine Fotos zu sehen. Mit „Hinzufügen …“ kommen Fotos, Karten oder ein neues Fotobuch in das aufgeklappte Projekt. Beim Öffnen von Fotoordnern wählst du mit gedrückter ⌘-Taste mehrere auf einmal; zu sehen sind immer die Fotos des Ordners, den du links anklickst. Vorhandenes verteilst du mit „Projekten zuordnen …“, bis dahin steht es unter „Ohne Projekt“. Ein Projekt ist nur eine Ordnung in der App: Deine Dateien bleiben, wo sie sind, und „Projekt entfernen …“ im Menü mit den drei Punkten löscht nichts. „Aus der Liste entfernen“ schließt einen Fotoordner und nimmt ihn aus der App, seine Fotos bleiben auf der Festplatte und in den Fotobüchern.

Fotobücher funktionieren wie Alben: Mit „Hinzufügen …“ und „Neues Fotobuch …“ legst du ein Buch an, mit der rechten Maustaste und „Zu Fotobuch hinzufügen“ kommen Fotos hinein, auch aus verschiedenen Ordnern. Fotoordner benennst du mit der rechten Maustaste oder im Menü mit den drei Punkten um, auf Wunsch gleich auch im Finder. Dort steht auch „Ordner verschieben …“, zum Beispiel von „Downloads“ nach „Bilder“; das geht innerhalb derselben Festplatte. Nimm für beides die App, denn wenn du Ordner im Finder umbenennst oder verschiebst, finden die Fotobücher ihre Fotos nicht mehr. Mit „Nicht verwendete Fotos löschen …“ siehst du dort alle Fotos des Ordners, die in keinem Fotobuch auf einer Seite oder dem Cover stehen, und legst sie in den Papierkorb; einzelne behältst du mit einem Klick. Im Fotobuch geht das auch nur für die nicht platzierten Fotos, mit „Löschen …“ unter „Nicht platziert“. Ein erneuter Import des Albums aus der Fotos-App holt sie wieder. Beim ersten Öffnen verteilt die App die Fotos auf Buchseiten und zeigt sie wie im aufgeschlagenen Buch. Danach bleibt deine Anordnung, neue Fotos findest du rechts im Tab „Fotos“ unter „Nicht platziert“. Von dort ziehst du sie auf die Seiten. Unter „Alle“ stehen auch die schon verwendeten Fotos mit ihrer Seitenzahl; ziehst du eins davon auf ein anderes Feld, tauschen die beiden den Platz. Der Vorschlag zeigt die Fotos ganz. Klicke auf eine Seite, um im Tab „Layout“ eine von 16 Vorlagen mit 1 bis 4 Fotos zu wählen, randlos, mit Rand oder unbeschnitten. Schneidet eine Vorlage Fotos an, holst du sie mit „Ganz zeigen“ zurück, für eine Seite oder das ganze Buch. Klicke auf ein Foto, um den Ausschnitt zu verschieben oder zu vergrößern. Fotos tauschst du, indem du eins auf das andere ziehst. Alles wird automatisch gespeichert, für jedes Buch einzeln.

Jedes Foto steht nur einmal im Buch. Ziehst du eins an eine andere Stelle, tauschen die beiden Fotos den Platz. Das gilt auch zwischen Cover und Seiten. Nimmst du ein Foto heraus, findest du es rechts unter „Nicht platziert“.

Ganz oben gestaltest du das Cover: ein Foto vorne, ein Foto über das ganze Cover, ein Foto mit Rand oder nur einen Titel, dazu Untertitel, Schriftart, Schriftgröße, Rückseite, Hintergrundfarbe und Buchrücken. Titel und Untertitel haben je eine eigene Größe und lassen sich fett oder kursiv setzen; Ausrichtung und Textfarbe gelten für beide. Ohne eigene Wahl nimmt die App eine gut lesbare Farbe. Wäre die gewählte Farbe auf dem Buchrücken kaum zu sehen, bleibt es dort bei der automatischen. Unbekannte Wörter werden beim Schreiben rot unterstrichen. Die Breite des Buchrückens richtet sich nach der Seitenzahl (Maße von myposter mit Standardpapier). Beim Softcover ist er schmaler; der Titel steht dort erst ab 5 mm Breite, das sind ungefähr 70 Seiten.

Ein Fotobuch öffnet sich so, dass die Doppelseite ganz zu sehen ist. Zum Vergrößern beim Bearbeiten spreizt du zwei Finger auf dem Trackpad, hältst ⌘ beim Scrollen oder nimmst + und − auf der Tastatur oder die beiden Lupen oben. Die Stelle unter dem Mauszeiger bleibt dabei stehen. Mit 0 passt eine Doppelseite genau ins Fenster. Ist sie größer als das Fenster, verschiebst du sie mit zwei Fingern in alle Richtungen. Mit den Pfeilen oben nimmst du Änderungen am Buch zurück (⌘Z) und wiederholst sie (⇧⌘Z), solange das Buch offen ist. Beim Schreiben in einem Textfeld gelten beide Tasten nur für die Wörter dort.

Mit **Textstilen** sehen Titel und Überschriften in allen Fotobüchern gleich aus. „Titel“, „Überschrift“ und „Fließtext“ sind schon da. Eigene legst du an, indem du einen Text gestaltest und rechts unter „Textstil“ die Option „Als Stil sichern …“ wählst. Dort weist du einem Text auch einen Stil zu; über den Pfeil neben „Neuer Text“ beginnst du gleich mit einem. Unter „Stile verwalten …“ änderst du mit dem Stift das Aussehen eines Stils, benennst Stile um oder löschst sie. „Ohne Stil“ setzt einen Text auf die Grundeinstellungen zurück. Änderst du einen Stil, bleiben schon gestaltete Texte, wie sie sind; bei ihnen steht dann „(geändert)“. Die Stile liegen auf diesem Mac und gelten für freie Texte, nicht für Cover und Ortsbeschriftung.

Einen Text überträgst du mit ⌘C und ⌘V auf andere Seiten oder in ein anderes Fotobuch: Text anklicken, kopieren, Zielseite anklicken, einfügen. Schrift, Farbe und Lage bleiben erhalten. Mit der rechten Maustaste geht es auch.

Solange der Reiter „Text“ offen ist, lassen sich nur Texte verschieben. Fotos bleiben an ihrem Platz.

Weißt du nicht mehr, wo ein Foto entstanden ist, klicke es im Buch mit der rechten Maustaste an und wähle „Auf der Karte zeigen“. Google Maps oder Apple Karten öffnet sich dann am Aufnahmeort, sofern er im Foto gespeichert ist.

Klickst du auf eine Seite, wählst du rechts ihren Hintergrund und ihr Layout. Eine Hintergrundfarbe gilt zuerst nur für diese Seite, mit „Für alle Seiten übernehmen“ für das ganze Buch. Schwarze oder weiße Schrift direkt auf dem Hintergrund wechselt dabei mit. Unter „Inhalt“ entscheidest du, was auf der Seite steht: „Eigene“ sind deine Fotos und Texte, die „Etappenliste“ kommt fertig aus einer Tour. Alle Layouts für eigene Inhalte stehen darunter. Mit „Neues Layout …“ legst du dort eigene Aufteilungen mit bis zu neun Feldern an und verwendest sie in allen Fotobüchern. Änderst oder löschst du ein eigenes Layout, bleiben Seiten, die es schon benutzen, wie sie sind. Die Bildchen zeigen genau, wie die Fotos dieser Seite liegen werden. Bei den hellgrauen bleiben die Fotos ganz, bei den dunkelgrauen füllen sie ihr Feld und werden dafür angeschnitten. Unter „Ohne Foto“ steht „Leere Seite“: Sie hat kein Fotofeld, wird in der Hintergrundfarbe gedruckt und bleibt auch beim neuen Verteilen der Fotos erhalten. Texte kannst du darauf trotzdem setzen. Die „Etappenliste“ gibt es, sobald du eine Tour angelegt hast: Sie füllt die Seite mit einer Tabelle aller Etappen samt Summe, passend neben die Übersichtskarte. Darunter stellst du Schriftart, Schriftgröße, Textfarbe und die gezeigten Spalten ein. Die Angaben kommen aus der Tour, Korrekturen in der Tour stehen also sofort auch in der Liste.

Mit „Orte“ steht der Aufnahmeort in Schriftgröße 10 unter jedem Foto, bei randlosen Fotos unten rechts darin. Der Name steht im Abstand zwischen zwei Fotos; der Abstand bleibt mit und ohne Namen gleich, und beim Ein- und Ausschalten verschiebt sich kein Foto. Schriftart, Schriftgröße (7 bis 14 Punkt) und Textfarbe wählst du für das ganze Buch im Reiter „Text“ unter „Ortsbeschriftung“, wenn dort kein Text markiert ist. In randlosen Fotos bleibt die Schrift weiß. Links in derselben Zeile kann deine eigene Bildunterschrift stehen: Foto anklicken, rechts den Text eintragen und „Bildunterschrift zeigen“ einschalten. Steht bei dem Foto kein Ortsname, rückt sie nach rechts an seine Stelle. Zuerst ist sie bei jedem Foto aus. Sie hat eine Zeile und dieselbe Schrift wie der Ort; ist sie zu lang, warnt die App und kürzt sie am Ende. Sind alle Fotos einer Seite am selben Ort, steht er nur einmal unten rechts auf der Seite. Der Schalter „Ortsbeschriftung zeigen“ ist dann nur bei dem Foto an, bei dem der Name steht. Schaltest du ihn bei einem anderen Foto ein, wandert der Name dorthin. Das Land lässt die App im Buch weg. Ein Doppelklick auf ein Foto zeigt es rechts oben groß, darunter Name, Aufnahmedatum, Ort und Ausschnitt. Im Reiter „Fotos“ steht derselbe Bereich oben, sobald du dort ein Foto anklickst. Dort schaltest du mit „Ortsbeschriftung zeigen“ den Ortsnamen nur für dieses Foto ein oder aus und setzt bei Bedarf „Land zum Ort schreiben“. „Alle ein“ und „Alle aus“ im Reiter „Text“ sowie „Orte“ oben gelten für alle Fotos und heben einzelne Einstellungen auf. Ein gelbes Dreieck warnt vor Fotos, die für ihre Größe zu wenig Bildpunkte haben.

Klicke rechts im Reiter „Text“ auf „Neuer Text“ und dann im Buch auf die Stelle, an der er stehen soll, auch auf Karten. Du schreibst direkt auf der Seite, Escape beendet das Schreiben, ein Doppelklick setzt es fort. Unbekannte Wörter sind rot unterstrichen, ein Rechtsklick darauf zeigt Vorschläge. Danach kannst du den Text verschieben; nahe der Seitenmitte rastet er ein. An den Punkten links und rechts änderst du die Breite, mit den Pfeiltasten schiebst du ihn um 1 mm, mit gedrückter Umschalttaste um 5 mm. Dort wählst du auch Schriftart, Größe, Fett, Kursiv, Ausrichtung, Farbe und Hintergrund. Für Texte, Ortsbeschriftung, Seiten und Cover gibt es überall dieselben Farben und „Eigene Farbe“. Auf einer leeren Seite entsteht so eine reine Textseite, etwa für ein neues Kapitel. Verteilst du die Fotos neu, bleibt jeder Text bei dem Foto, mit dem er auf einer Seite stand.

Oben in der Leiste legst du die Anzahl der Seiten fest, beim Anlegen eines Buchs auch gleich im Fenster. Du kannst leere Seiten anhängen, ohne dass sich etwas verschiebt, oder alle Fotos auf genau so viele Seiten verteilen lassen.

Mit „Vorschau“ oder der Leertaste blätterst du durch das fertige Buch, vom Cover bis zur Rückseite. Es liegt dort wie ein gebundenes Buch: mit festem, eckigem Einband samt Falz neben dem Buchrücken, leicht gewölbten Seiten und einem Seitenstapel, der beim Blättern von rechts nach links wandert. Schatten und Wölbung gibt es nur in der Vorschau, gedruckt und exportiert werden sie nicht. Fotos mit Rand und Titel sitzen auf dem Cover in der Mitte der Fläche neben dem Falz, auch im Druck. Die Lage des Falzes ist nach Fotos fertiger Bücher geschätzt. Ein Softcover schließt mit den Seiten ab und hat statt des Falzes eine schmale Rille, 7 mm neben dem Buchrücken. Weiter geht es mit den Pfeiltasten, einem Klick auf die rechte oder linke Seite oder dem Schieber unten. Zum Vergrößern bis 400 % spreizt du zwei Finger auf dem Trackpad, hältst ⌘ beim Scrollen oder nimmst + und − unten rechts oder auf der Tastatur. Den Ausschnitt verschiebst du mit zwei Fingern oder durch Ziehen. Geblättert wird dann mit den Pfeiltasten, und mit 0 siehst du wieder das ganze Buch. Mit Esc kommst du zum Bearbeiten zurück, auf die Seite, die du gerade gesehen hast.

„Seiten exportieren“ speichert jede Seite als JPG-Datei mit 300 dpi: `Seite 001.jpg`, `Seite 002.jpg` und so weiter. Vorher wählst du, ob alle Seiten gespeichert werden, nur die markierte oder bestimmte, zum Beispiel „5, 8–12“; auch das Cover geht einzeln. Einzelne Seiten behalten im Dateinamen ihre Nummer. Bei myposter legst du jedes davon über die ganze Seite. Gibt es ein Cover, liegt es als `Cover.jpg` dabei: Rückseite, Buchrücken und Vorderseite in einem Bild, das du über das ganze Cover legst. Es gibt zwei Formate von myposter im Digitaldruck: A4 quer mit Hardcover (27,3 × 21,1 cm) und 20 × 20 cm mit Softcover (20,8 × 21,1 cm). Davon werden rundherum 3 mm abgeschnitten. Das Format wählst du beim Anlegen des Fotobuchs. Karten bekommen auf der kleineren Seite einen gröberen Maßstab, wenn die Strecke sonst nicht passt. Weitere Formate lassen sich in `BookPages.swift` ergänzen.

## Karten der Etappen

In der Seitenleiste lädst du im aufgeklappten Projekt über „Hinzufügen …“ mit „Karten aus komoot laden …“ (später oben unter „Hinzufügen“) alle Etappen einer komoot-Collection auf einmal. Beim ersten Mal meldest du dich im Fenster auf der Seite von komoot an. Danach zeigt die App alle deine Collections mit Titelbild, und du wählst eine aus. Mit dem Suchfeld kannst du die Liste filtern. Oben schaltest du auf „Geplant“ oder „Gefahren“ um und kreuzt einzelne Touren an, auch mehrere. Sie kommen als Etappen in die geöffnete Tour oder in eine neue. Geplante Touren bekommen kein Datum, weil bei komoot nur steht, wann sie gespeichert wurden. Die App öffnet eine Etappe nach der anderen und benutzt dort komoots eigenen Knopf „GPX-Datei herunterladen“. Die Region, in der eine Tour beginnt, muss dafür bei komoot freigeschaltet sein. Nummer, Kilometer, Höhenmeter und Fahrzeit übernimmt sie von komoot, Start und Ziel aus dem Namen der Tour oder über die Ortssuche. Tragen nicht alle Touren eine Nummer im Namen, ordnet die App die Etappen nach dem Datum. Lädst du dieselbe Collection noch einmal, kommen nur fehlende Etappen dazu. Steht eine Tour nicht in der Reihenfolge ihrer Tage, erscheint oben der Knopf „Nach Datum ordnen“; er nummeriert die Etappen neu.

Die Übersicht zeigt alle Etappen als fertige Karten. Ein Klick öffnet eine Etappe, dort kannst du alle Angaben korrigieren. Auf der Karte steht neben der Nummer der Tag der Etappe, ohne Jahr. Er kommt aus der Aufzeichnung. Statt aus komoot kannst du Strecken auch als GPX-Dateien hinzufügen. Dann berechnet die App die Werte selbst, und sie weichen etwas von komoot ab.

Ab zwei Etappen gibt es immer auch eine Übersichtskarte. Sie steht als erste in der Übersicht, zeigt alle Etappen mit ihren Nummern und die Summen der ganzen Tour und ändert sich von selbst mit. Sie hat ihren eigenen Maßstab. Im Fotobuch kommt sie auf die rechte Seite vor der ersten Etappe.

Alle Karten haben denselben Maßstab, damit sich die Etappen vergleichen lassen. Für eine kurze Etappe, etwa eine Wanderung, wählst du rechts bei ihren Angaben oder im Fotobuch auf ihrer Kartenseite einen eigenen. „Automatisch“ nimmt den genauesten runden Maßstab, bei dem auch die größte Etappe auf die Seite passt. Du kannst auch einen festen wählen. Enthält ein Fotobuch Etappen aus mehreren Touren, gilt für alle der Maßstab, der am meisten zeigt.

Mit „Stil“ wählst du oben oder im Fotobuch auf einer Kartenseite, wie alle Karten der Tour aussehen. „Gelände“ zeigt Berge und Täler mit Schatten, bei großen Maßstäben bis 1:100.000 auch Höhenlinien mit einzelnen Höhenangaben. An Bergen steht die Höhe in Metern. Fehlt sie in den Kartendaten oder ist sie dort offensichtlich falsch, nimmt die App einen gerundeten Wert aus den Höhendaten und schreibt „ca.“ davor. Je kleiner der Maßstab, desto weniger Namen stehen auf der Karte. Orte an der Strecke haben Vorrang. Beschriftet sind auch Hochebenen und Gebirge, Flüsse entlang ihres Laufs und Seen, die größten zuerst. Die Namen der Hochebenen stammen von den Nationalparks und Landschaftsschutzgebieten, die dort liegen. „Vereinfacht“ ist hell und ruhig, damit vor allem die Route auffällt. Du kannst jederzeit wechseln.

Ins Fotobuch kommt eine Karte immer als ganze, randlose Seite: im geöffneten Buch mit „Karte“ in der oberen Leiste, oder in der geöffneten Tour gleich alle auf einmal. Die App vergleicht das Datum der Etappe mit den Aufnahmedaten der Fotos und setzt jede Karte auf eine linke Seite vor die Fotos dieses Tages. Deine Fotoseiten behalten dabei ihr Layout. Eine neue Karte bringt eine leere Seite mit, also eine ganze Doppelseite. So bleiben alle folgenden Seiten links oder rechts, wo sie waren. Auch das Plus im Reiter „Layout“ fügt immer eine ganze Doppelseite ein. Schon eingefügte Karten bleiben an ihrer Stelle, wenn eine weitere dazukommt. Hat eine Etappe keine Fotos, bleibt die Seite neben ihrer Karte leer. Das Infofeld schiebst du mit der Maus dorthin, wo es nicht stört. Es bleibt immer innerhalb der Schnittkante. Mit „Infofeld anzeigen“ im Reiter „Layout“ blendest du es auf der gewählten Karte aus, zum Beispiel auf der Übersichtskarte neben der Etappenliste. Darunter wählst du Schriftart, Schriftgröße und Textfarbe des Infofelds und die „Farbe der Route“, jeweils für alle Karten im Buch. Die Farbe der Route haben auch Etappe und Datum im Infofeld und die Nummern auf der Übersichtskarte und in der Etappenliste. Kartenseiten zählen zur Seitenzahl des Buchs, und beim neuen Verteilen der Fotos bleiben sie erhalten. Der Export zeichnet die Karte in voller Druckauflösung mit denselben Funktionen wie die Vorschau.

Die Kartendaten stammen von [OpenStreetMap](https://www.openstreetmap.org/copyright), aufbereitet von [OpenMapTiles](https://openmaptiles.org) und geliefert von [OpenFreeMap](https://openfreemap.org). Die Höhen für „Gelände“ stammen aus den freien [Terrain Tiles von Mapzen](https://github.com/tilezen/joerd/blob/master/docs/attribution.md). Darin stecken Daten von © Kartverket (Norwegen), offene Daten Österreichs – Digitales Geländemodell (DGM) Österreich, © Environment Agency 2015 (Großbritannien), Copernicus und EU-DEM der Europäischen Union, USGS (3DEP, GMTED2010 und SRTM), NOAA (ETOPO1) und weiteren Ämtern. Abgefragt wird nur der Kartenausschnitt, nicht deine Strecke. Die Quelle steht klein auf jeder Karte und muss dort bleiben. Einmal geladene Karten funktionieren auch ohne Internet.

## Fotos bearbeiten

Die Bearbeitung ist aufgebaut wie in Apples Fotos-App: oben „Anpassen“, „Filter“ und „Zuschneiden“, rechts die Regler. „Fertig“ oder die Eingabetaste sichert, Esc bricht ab, M zeigt das Original, solange du die Taste hältst, A, F und C wechseln den Bereich. Der Zauberstab stellt die Regler automatisch ein, noch ein Klick stellt sie zurück.

Die Originaldateien bleiben unverändert. Auch der Ausschnitt lässt sich jederzeit ändern: Beim Zuschneiden, Begradigen und Kippen siehst du das ganze Foto und ziehst den Rahmen darauf, wohin du willst. Die App speichert nur die Einstellungen (unter `~/Library/Application Support`) und rechnet sie beim Exportieren in die Kopien ein. Bearbeitete JPEG-, HEIC-, PNG- und TIFF-Fotos behalten ihr Format, andere Formate wie RAW werden zu JPEG. Bewertungen mit KI beziehen sich auf das Original.

## Fotos aus der Fotos-App

Der Import kopiert die Fotos eines Albums nach `Bilder/Bildauswahl/<Albumname>` und öffnet den Ordner. Den Zielordner kannst du im Import-Fenster ändern. Bearbeitete Fotos kommen in der bearbeiteten Fassung, Videos werden übersprungen. Die Mediathek wird nur gelesen. Ein erneuter Import desselben Albums holt nur neue und geänderte Fotos, Kopien von inzwischen entfernten Fotos bleiben im Ordner.

Statt eines Albums kannst du auch einzelne Fotos aus der ganzen Mediathek wählen oder mit „Zeitraum wählen …“ alle Fotos zwischen zwei Daten suchen und daraus auswählen. Sie sammeln sich im Ordner `Einzelne Fotos`, weitere Fotos kommen einfach dazu. Hast du einen eigenen Zielordner festgelegt, landen alle Fotos direkt darin, ohne Unterordner.

## KI und Datenschutz

Apple Vision und Modelle über LM Studio laufen auf dem Mac. Wählst du OpenAI oder Anthropic, schickt die App verkleinerte Fotovorschauen und beim Buchvergleich das Buchziel an diesen Anbieter. API-Schlüssel liegen im macOS-Schlüsselbund. Zeigst du Orte an oder schreibst sie beim Export ins Foto, fragt die App die Ortsnamen bei Apple ab und schickt dafür gerundete Koordinaten, keine Fotos. Mit „Auf der Karte zeigen“ übergibst du den genauen Aufnahmeort des Fotos an Google Maps oder Apple Karten, das Foto selbst nicht. Gefundene Orte merkt sie sich unter `~/Library/Application Support`. Für die Karten lädt die App Kartendaten von OpenFreeMap. Dabei erfährt der Anbieter, welche Gegend du ansiehst, aber nicht deine Strecke. Fehlende Start- und Zielorte schlägt sie mit gerundeten Koordinaten bei Apple nach. Die GPX-Dateien bleiben auf dem Mac. Bei komoot meldest du dich nur auf der Seite von komoot an. Dein Passwort liest und speichert die App nicht. Die Anmeldung bleibt wie in einem Browser erhalten, bis du im Fenster auf „Abmelden“ klickst.

## Herkunft und Lizenz

Bildauswahl basiert auf dem Quellcode von [Blitzbild](https://github.com/cmagnussen/blitzbild-app) (Version 3.0.0, Commit `2fce6e3`), veröffentlicht unter der [MIT-Lizenz](LICENSE). Es ist ein unabhängiges Projekt, stammt nicht von den Blitzbild-Machern und wird nicht von ihnen empfohlen.
