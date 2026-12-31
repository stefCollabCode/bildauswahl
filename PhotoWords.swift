import Foundation

// Deutsche Suchwörter zu dem, was Apple Vision auf Fotos erkennt.

enum PhotoWords {
    /// Je Zeile eine Bezeichnung von Vision und die Wörter, unter denen man danach sucht. Übergeordnete Begriffe nennt Vision meist selbst dazu.
    private static let table = """
    outdoor draußen natur
    land landschaft
    sky himmel
    blue_sky himmel blau blauerhimmel
    cloudy wolken wolke bewölkt himmel
    sun sonne
    sunset_sunrise sonnenuntergang sonnenaufgang abendrot morgenrot abendstimmung dämmerung
    night_sky nacht nachthimmel sterne sternenhimmel
    moon mond
    rainbow regenbogen
    aurora nordlicht nordlichter polarlicht polarlichter
    lightning blitz gewitter
    storm sturm unwetter
    thunderstorm gewitter unwetter
    tornado tornado wirbelsturm
    haze nebel dunst
    blizzard schneesturm schnee
    snow schnee winter
    ice eis
    frozen gefroren eis
    iceberg eisberg
    glacier gletscher
    snowball schneeball schnee
    snowman schneemann schnee
    igloo iglu
    mountain berg berge gebirge gipfel
    hill hügel berg
    cliff klippe klippen felswand steilküste
    canyon schlucht canyon
    rocks felsen fels steine stein
    cave höhle
    volcano vulkan
    lava lava vulkan
    geyser geysir
    desert wüste
    sand sand
    sand_dune düne dünen sand
    sandcastle sandburg strand
    beach strand meer küste
    shore ufer küste strand
    ocean meer ozean see
    island insel
    coral_reef korallenriff riff korallen
    water wasser
    water_body wasser gewässer
    waterways wasserweg fluss kanal
    river fluss
    creek bach
    lake see
    waterfall wasserfall
    pool pool schwimmbad becken
    fountain brunnen springbrunnen
    wetland moor sumpf feuchtgebiet
    underwater unterwasser
    harbour hafen
    pier steg seebrücke pier
    dock steg anleger
    shipyard werft
    dam staudamm damm
    lighthouse leuchtturm
    forest wald
    tree baum bäume
    evergreen nadelbaum tanne fichte
    palm_tree palme palmen
    oak_tree eiche
    maple_tree ahorn
    willow weide
    eucalyptus_tree eukalyptus
    sequoia mammutbaum
    bonsai bonsai
    branch ast zweig
    foliage laub blätter
    plant pflanze pflanzen
    vegetation pflanzen grün
    shrub busch strauch
    grass gras wiese rasen
    moss moos
    ferns farn
    cactus kaktus
    ivy efeu
    clover klee
    jungle dschungel urwald
    flower blume blumen blüte
    blossom blüte blüten
    bouquet blumenstrauß strauß blumen
    flower_arrangement blumenstrauß blumen
    rose rose
    tulip tulpe
    sunflower sonnenblume
    daisy gänseblümchen margerite
    daffodil narzisse osterglocke
    dandelion löwenzahn pusteblume
    dahlia dahlie
    lily lilie
    orchid orchidee
    carnation nelke
    chrysanthemum chrysantheme
    marigold ringelblume
    petunia petunie
    snapdragon löwenmäulchen
    cornflower kornblume
    begonia begonie
    poinsettia weihnachtsstern
    garden garten
    greenhouse gewächshaus
    orchard obstgarten
    vineyard weinberg
    agriculture landwirtschaft feld acker
    farm bauernhof hof
    barn scheune stall
    silo silo
    rice_field reisfeld
    straw_hay heu stroh
    wheat weizen getreide
    corn mais
    mushroom pilz pilze
    park park
    path weg pfad
    trail wanderweg weg pfad
    dirt_road feldweg schotterweg weg
    road straße
    road_other straße weg
    street straße
    sidewalk gehweg bürgersteig
    alley gasse
    crosswalk zebrastreifen
    driveway einfahrt
    bridge brücke
    tunnel tunnel
    parking_lot parkplatz
    traffic_light ampel
    street_sign verkehrsschild schild straßenschild
    sign schild
    cityscape stadt skyline
    skyscraper hochhaus wolkenkratzer
    building gebäude haus
    structure bauwerk
    house_single haus wohnhaus
    domicile haus wohnhaus
    apartment wohnung wohnhaus
    tower turm
    belltower kirchturm glockenturm
    clock_tower uhrturm turm
    castle burg schloss
    ruins ruine ruinen
    dome kuppel
    monument denkmal monument
    statue statue skulptur denkmal
    obelisk obelisk
    pyramid pyramide
    megalith megalith steinkreis
    arch bogen torbogen
    roof dach
    chimney schornstein
    window fenster
    stained_glass buntglas kirchenfenster
    door tür
    stairs treppe stufen
    escalator rolltreppe
    elevator aufzug fahrstuhl
    balcony balkon
    porch veranda
    patio terrasse
    deck terrasse deck
    fence zaun
    windmill windmühle mühle
    watermill wassermühle mühle
    wind_turbine windrad windkraft
    solar_panel solaranlage
    museum museum
    library bibliothek bücherei
    theater theater
    stadium stadion
    arena arena stadion
    airport flughafen
    train_station bahnhof
    hospital krankenhaus
    classroom klassenzimmer schule
    restaurant restaurant gaststätte
    storefront laden geschäft schaufenster
    interior_shop laden geschäft
    zoo zoo tierpark
    aquarium aquarium
    amusement_park freizeitpark
    fairground jahrmarkt kirmes rummel
    ferris_wheel riesenrad
    rollercoaster achterbahn
    carousel karussell
    carnival karneval fasching
    circus zirkus
    playground spielplatz
    slide_toy rutsche
    swing_playground schaukel
    seesaw wippe
    grave grab friedhof
    camping camping zelten zelt campingplatz
    tent zelt camping zelten
    fire feuer
    flame flamme feuer
    embers glut feuer
    fireplace kamin
    fireworks feuerwerk silvester
    sparkler wunderkerze
    pyrotechnics feuerwerk
    candle kerze kerzen
    lantern laterne
    lamppost straßenlaterne laterne
    hammock hängematte
    bench bank parkbank
    hiking wandern wanderung
    backpack rucksack
    luggage gepäck koffer
    suitcase koffer
    map karte landkarte
    compass kompass
    binoculars fernglas
    bicycle fahrrad rad velo
    cycling radfahren radtour fahrrad radfahrer
    motorcycle motorrad
    scooter roller motorroller
    vehicle fahrzeug
    automobile auto wagen
    car auto wagen
    convertible cabrio auto
    sportscar sportwagen auto
    suv geländewagen auto
    jeep jeep auto
    van transporter lieferwagen bulli
    motorhome wohnmobil camper
    truck lastwagen lkw
    semi_truck lastwagen lkw
    bus bus
    train zug bahn eisenbahn
    train_real zug bahn eisenbahn
    track_rail schienen gleise
    railroad schienen gleise eisenbahn
    streetcar straßenbahn tram
    tramway straßenbahn tram
    monorail einschienenbahn
    cableway seilbahn gondel
    chairlift sessellift lift
    tractor traktor trecker
    firetruck feuerwehr feuerwehrauto
    police_car polizei polizeiauto
    ambulance krankenwagen rettungswagen
    aircraft flugzeug
    airplane flugzeug
    helicopter hubschrauber
    balloon_hotair heißluftballon ballon
    balloon luftballon ballon
    hangglider drachenflieger gleitschirm
    parachute fallschirm
    boat boot schiff
    watercraft boot schiff wasserfahrzeug
    sailboat segelboot segelschiff segeln
    rowboat ruderboot boot
    speedboat motorboot boot
    canoe kanu
    kayak kajak paddeln
    rafting rafting
    cruise_ship kreuzfahrtschiff schiff fähre
    houseboat hausboot
    yacht jacht yacht
    barge lastkahn
    warship kriegsschiff
    animal tier tiere
    mammal säugetier
    dog hund hunde
    canine hund
    cat katze katzen
    adult_cat katze
    kitten kätzchen katze
    feline katze
    horse pferd pferde
    equestrian reiten pferd
    donkey esel
    cow kuh kühe rind
    sheep schaf schafe
    goat ziege ziegen
    pig schwein
    llama lama alpaka
    camel kamel
    deer reh hirsch
    elk elch
    moose elch
    fox fuchs
    coyote_wolf wolf
    bear bär
    panda panda
    koala koala
    kangaroo känguru
    lion löwe
    tiger tiger
    leopard leopard
    elephant elefant
    giraffe giraffe
    zebra zebra
    lemur lemur
    hippopotamus nilpferd
    rhinoceros nashorn
    rabbit hase kaninchen
    squirrel eichhörnchen
    hedgehog igel
    raccoon waschbär
    otter otter
    hamster hamster
    rodent nagetier maus
    rat ratte
    bison bison
    seal robbe seehund
    sealion seelöwe robbe
    walrus walross
    whale wal
    dolphin delfin
    cetacean wal delfin
    shark hai
    fish fisch fische
    starfish seestern
    jellyfish qualle
    crab krabbe krebs
    lobster hummer
    seashell muschel muscheln
    snail schnecke
    bird vogel vögel
    gull möwe möwen
    swan schwan
    heron reiher
    stork storch
    puffin papageientaucher
    pelican pelikan
    penguin pinguin
    flamingo flamingo
    eagle adler
    owl eule
    raven rabe krähe
    pigeon taube
    dove taube
    sparrow spatz
    woodpecker specht
    peacock pfau
    ostrich strauß
    parrot papagei
    poultry huhn hühner
    nest nest
    birdhouse vogelhaus
    insect insekt
    bee biene
    beehive bienenstock
    butterfly schmetterling
    dragonfly libelle
    ladybug marienkäfer
    ant ameise
    spider spinne
    spiderweb spinnennetz
    snake schlange
    lizard eidechse
    turtle schildkröte
    tortoise schildkröte
    frog frosch
    alligator_crocodile krokodil
    people menschen personen leute person
    adult erwachsene mensch person
    child kind kinder
    teen jugendliche
    baby baby
    crowd menschenmenge publikum
    bride braut hochzeit
    groom bräutigam hochzeit
    wedding hochzeit
    wedding_dress brautkleid hochzeit
    wedding_cake hochzeitstorte hochzeit
    celebration feier fest party
    ceremony feier zeremonie
    birthday_cake geburtstagstorte geburtstag kuchen
    graduation abschluss
    parade umzug parade
    concert konzert
    dancing tanzen tanz
    performance auftritt aufführung bühne
    christmas_tree weihnachtsbaum weihnachten tannenbaum
    christmas_decoration weihnachten weihnachtsdeko
    santa_claus weihnachtsmann nikolaus weihnachten
    easter_egg osterei ostern
    jack_o_lantern kürbis halloween
    gift geschenk geschenke
    costume kostüm verkleidung
    food essen speise
    bread brot
    baked_goods gebäck brot
    croissant croissant
    pretzel brezel
    cake kuchen torte
    cake_regular kuchen torte
    cupcake muffin
    waffle waffel
    pancake pfannkuchen
    cookie keks kekse
    dessert nachtisch nachspeise dessert
    ice_cream eis eiscreme eiswaffel
    frozen_dessert eis eiscreme
    chocolate schokolade
    candy süßigkeiten bonbon
    pizza pizza
    pasta nudeln pasta
    spaghetti spaghetti nudeln
    rice reis
    soup suppe
    salad salat
    sandwich sandwich brötchen
    hamburger hamburger burger
    fries pommes
    sausage wurst
    hotdog hotdog
    meat fleisch
    steak steak
    grill grill grillen
    seafood meeresfrüchte fisch
    sushi sushi
    egg ei eier
    fried_egg spiegelei
    cheese käse
    butter butter
    fruit obst früchte
    apple apfel
    banana banane
    oranges orange orangen
    lemon zitrone
    grape trauben weintrauben
    strawberry erdbeere erdbeeren
    raspberry himbeere himbeeren
    blueberry blaubeere heidelbeere
    blackberry brombeere brombeeren
    berry beeren beere
    cherry kirsche kirschen
    peach pfirsich
    pear birne
    plum pflaume
    watermelon wassermelone melone
    pineapple ananas
    vegetable gemüse
    tomato tomate tomaten
    potato kartoffel kartoffeln
    carrot karotte möhre
    cucumber gurke
    pumpkin kürbis
    onion zwiebel
    drink getränk trinken
    coffee kaffee
    tea_drink tee
    beer bier
    wine wein
    red_wine rotwein wein
    white_wine weißwein wein
    cocktail cocktail
    juice saft
    bottle flasche
    cup tasse becher
    mug tasse becher
    drinking_glass glas
    plate teller
    tableware geschirr
    table tisch
    chair stuhl
    sofa sofa couch
    bed bett
    bedroom schlafzimmer
    kitchen küche
    kitchen_room küche
    living_room wohnzimmer
    dining_room esszimmer
    bathroom bad badezimmer
    bathroom_room bad badezimmer
    interior_room zimmer raum innenraum
    furniture möbel
    lamp lampe
    book buch
    bookshelf bücherregal
    newspaper zeitung
    document dokument text
    screenshot bildschirmfoto screenshot
    handwriting handschrift
    painting gemälde bild
    art kunst
    graffiti graffiti
    clock uhr
    watch armbanduhr uhr
    phone telefon handy
    computer computer
    laptop laptop computer
    television fernseher
    camera kamera
    tripod stativ
    umbrella regenschirm schirm sonnenschirm
    hat hut mütze
    sunhat sonnenhut hut
    helmet helm fahrradhelm
    sunglasses sonnenbrille
    eyeglasses brille
    shoes schuhe schuh
    footwear schuhe
    boot stiefel
    jacket jacke
    clothing kleidung
    lifejacket schwimmweste
    flag flagge fahne
    toy spielzeug
    doll puppe
    stuffed_animals kuscheltier teddy
    kite drachen
    ball ball
    sport sport
    soccer fußball
    football football
    basketball basketball
    volleyball volleyball
    tennis tennis
    golf golf
    swimming schwimmen baden
    diving tauchen
    snorkeling schnorcheln
    surfing surfen
    surfboard surfbrett surfen
    windsurfing windsurfen surfen
    kiteboarding kitesurfen
    fishing angeln
    rock_climbing klettern
    skiing skifahren ski
    ski_equipment ski skifahren
    snowboarding snowboard
    sled schlitten
    sledding schlittenfahren rodeln schlitten
    ice_skating schlittschuhlaufen eislaufen
    skateboarding skateboard
    yoga yoga
    martial_arts kampfsport
    sunbathing sonnenbaden strand
    musical_instrument musikinstrument musik instrument
    guitar gitarre
    piano klavier
    violin geige
    drum trommel schlagzeug
    trumpet trompete
    accordion akkordeon
    flute flöte
    microphone mikrofon
    speakers_music lautsprecher
    basket_container korb
    bucket eimer
    wood_natural holz
    wood_processed holz
    light licht
    mailbox briefkasten
    scarecrow vogelscheuche
    dinosaur dinosaurier
    skeleton skelett
    wheelchair rollstuhl
    stroller kinderwagen
    shopping_cart einkaufswagen
    money geld
    car_seat kindersitz
    """
    static let words: [String: [String]] = {
        var all = [String: [String]]()
        for line in table.split(separator: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            if let key = parts.first { all[key] = parts.dropFirst().map(fold) }
        }
        return all
    }()
    private static let known = Set(words.values.flatMap { $0 })
    /// Umlaute und Großschreibung spielen keine Rolle, ß gilt als ss.
    static func fold(_ s: String) -> String { s.replacingOccurrences(of: "ß", with: "ss").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "de_DE")) }
    private static let endings: Set<String> = ["e", "n", "s", "en", "er", "es", "ern", "em"]

    /// Die Bezeichnungen von Vision zu einem eingegebenen Wort. „See“ meint nur den See und nicht den Seehund, „Fahrräder“ auch das Fahrrad.
    static func labels(_ term: String) -> Set<String> {
        let term = fold(term)
        guard term.count >= 2 else { return [] }
        func plural(_ word: String) -> Bool { word.count >= 3 && term.hasPrefix(word) && endings.contains(String(term.dropFirst(word.count))) }
        let test: (String) -> Bool
        if known.contains(term) { test = { $0 == term || plural($0) } }
        else if known.contains(where: plural) { test = plural }
        else if term.count >= 3 { test = { $0.hasPrefix(term) } } else { return [] }
        return Set(words.filter { $0.value.contains(where: test) }.map(\.key))
    }
}
