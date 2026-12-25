module Copy.Palette exposing (describe, found, kinds, showAll, word)

{-| The texts of the command palette, the shortcut help and the search page.
-}

import Copy exposing (pick)
import Copy.Routes as Routes
import Copy.Vehicles as Vehicles
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "goTo" ->
            pick locale "Gå til" "Go to"

        "create" ->
            pick locale "Opprett" "Create"

        "actions" ->
            pick locale "Handlinger" "Actions"

        "hits" ->
            pick locale "Treff" "Found"

        "noHits" ->
            pick locale "Ingen treff på teksten" "Nothing matches the text"

        "placeholder" ->
            pick locale "Søk eller velg en kommando" "Search or choose a command"

        "topBar" ->
            pick locale "Søk" "Search"

        "palette" ->
            pick locale "Kommandopalett" "Command palette"

        "openPalette" ->
            pick locale "Åpne kommandopaletten" "Open the command palette"

        "help" ->
            pick locale "Vis hurtigtastene" "Show the keyboard shortcuts"

        "helpGroup" ->
            pick locale "Hjelp" "Help"

        "helpTitle" ->
            pick locale "Hurtigtaster" "Keyboard shortcuts"

        "newOrder" ->
            pick locale "Ny ordre" "New order"

        "newCustomer" ->
            pick locale "Ny kunde" "New customer"

        "newRoute" ->
            pick locale "Planlegg ruter for i morgen" "Plan routes for tomorrow"

        "newShift" ->
            pick locale "Planlegg skift" "Plan shifts"

        "newWorkOrder" ->
            pick locale "Ny arbeidsordre" "New work order"

        "planTomorrow" ->
            pick locale "Dagsplan for i morgen" "Day plan for tomorrow"

        "language" ->
            pick locale "Switch to English" "Bytt til norsk"

        "dark" ->
            pick locale "Mørk visning" "Dark mode"

        "light" ->
            pick locale "Lys visning" "Light mode"

        "compact" ->
            pick locale "Kompakt tetthet" "Compact density"

        "normal" ->
            pick locale "Normal tetthet" "Normal density"

        "pause" ->
            pick locale "Stopp direkte oppdateringer" "Pause live updates"

        "resume" ->
            pick locale "Start direkte oppdateringer" "Resume live updates"

        "signOut" ->
            pick locale "Logg ut" "Sign out"

        "find" ->
            pick locale "Søk i listen" "Search the list"

        "page" ->
            pick locale "Denne siden" "This page"

        "previousDay" ->
            pick locale "Forrige dag" "Previous day"

        "nextDay" ->
            pick locale "Neste dag" "Next day"

        "undo" ->
            pick locale "Angre" "Undo"

        "redo" ->
            pick locale "Gjør om" "Redo"

        "save" ->
            pick locale "Lagre rekkefølgen" "Save the sequence"

        "acknowledge" ->
            pick locale "Bekreft avviket" "Acknowledge the exception"

        "resolve" ->
            pick locale "Gå til løsningen av avviket" "Go to the exception's resolution"

        "queueMove" ->
            pick locale "Neste i køen" "Next in the queue"

        "queueBack" ->
            pick locale "Forrige i køen" "Previous in the queue"

        "scheduleMove" ->
            pick locale "Flytt i vaktplanen" "Move in the schedule"

        "searchTitle" ->
            pick locale "Søk" "Search"

        "searchLabel" ->
            pick locale "Søk i ordrer, kunder, ruter, sjåfører og kjøretøy" "Search orders, customers, routes, drivers and vehicles"

        "searchHint" ->
            pick locale "Skriv minst to tegn." "Type at least two characters."

        "narrowTitle" ->
            pick locale "Denne siden trenger et bredere vindu" "This screen needs a wider window"

        "narrowBody" ->
            pick locale "Siden er laget for minst 1024 piksler. Her ruller tavler og vaktplan sidelengs i sin egen ramme." "The page is made for at least 1024 pixels. Here boards and the schedule scroll sideways in their own frame."

        _ ->
            key


showAll : Locale -> String -> String
showAll locale text =
    pick locale ("Vis alle treff på «" ++ text ++ "»") ("Show everything found for \"" ++ text ++ "\"")


found : Locale -> Int -> String
found locale count =
    pick locale (String.fromInt count ++ " treff, høyst 8 av hver type") (String.fromInt count ++ " found, at most 8 of each kind")


{-| The kinds in the order the page shows them, with their headings.
-}
kinds : Locale -> List ( String, String )
kinds locale =
    [ ( "order", pick locale "Ordrer" "Orders" )
    , ( "customer", pick locale "Kunder" "Customers" )
    , ( "route", pick locale "Ruter" "Routes" )
    , ( "driver", pick locale "Sjåfører" "Drivers" )
    , ( "vehicle", pick locale "Kjøretøy" "Vehicles" )
    ]


{-| The line under a hit: what it is, its own text and its status as a word.
-}
describe : Locale -> { a | kind : String, hint : String, variant : String, status : String } -> String
describe locale hit =
    let
        ( kind, status ) =
            case hit.kind of
                "order" ->
                    ( pick locale "Ordre" "Order", Copy.status locale hit.status )

                "customer" ->
                    ( pick locale "Kunde" "Customer", "" )

                "route" ->
                    ( pick locale "Rute" "Route", Routes.statusName locale hit.status )

                "driver" ->
                    ( pick locale "Sjåfør" "Driver", "" )

                _ ->
                    ( Vehicles.kindName locale hit.variant, Vehicles.statusName locale hit.status )
    in
    [ kind, hit.hint, status ] |> List.filter ((/=) "") |> String.join " · "
