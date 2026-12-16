module Copy.Dispatch exposing
    ( addedMessage
    , boardLabel
    , columnTitle
    , freeText
    , loadText
    , movedMessage
    , paceText
    , refusedMove
    , removedMessage
    , stopsText
    , undoneMessage
    , word
    )

{-| The texts of the dispatch board (screen 14), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "title" ->
            pick locale "Utsendelse" "Dispatch"

        "previous" ->
            pick locale "Forrige dag" "Previous day"

        "next" ->
            pick locale "Neste dag" "Next day"

        "today" ->
            pick locale "I dag" "Today"

        "depot" ->
            pick locale "Depot" "Depot"

        "keepsPlace" ->
            pick locale "Ordrene beholder plassen sin her. Endre rekkefølgen i sekvensredigeringen." "Orders keep their place here. Reorder in the sequence editor."

        "boardA" ->
            pick locale "Ruter etter status" "Routes by status"

        "boardB" ->
            pick locale "Dagens utildelte" "Today's unassigned"

        "helpB" ->
            pick locale "Et stopp settes der det gir minst forsinkelse. Endre rekkefølgen i sekvensredigeringen." "A stop is placed where it adds least lateness. Reorder in the sequence editor."

        "helpA" ->
            pick locale "Flytt en rute til neste status med «Flytt til». Lasteplassene begrenser Lasting." "Move a route to its next status with \"Move to\". The loading bays limit Loading."

        "readOnly" ->
            pick locale "Du kan se tavlen, men ikke flytte noe her." "You can read the board but not move anything on it."

        "unassigned" ->
            pick locale "Utildelt" "Unassigned"

        "noVehicle" ->
            pick locale "ingen bil" "no vehicle"

        "noDriver" ->
            pick locale "Ingen sjåfør" "No driver"

        "lateRisk" ->
            pick locale "Forsinkelsesfare" "Late risk"

        "violations" ->
            pick locale "Regelbrudd" "Rule breaks"

        "open" ->
            pick locale "Åpne rute" "Open route"

        "sequence" ->
            pick locale "Sekvens" "Sequence"

        "print" ->
            pick locale "Skriv ut kjøreliste" "Print run sheet"

        "close" ->
            pick locale "Lukk" "Close"

        "undo" ->
            pick locale "Angre" "Undo"

        "refusedTitle" ->
            pick locale "Flyttingen ble avvist" "The move was refused"

        "savedTitle" ->
            pick locale "Flyttet" "Moved"

        "problem" ->
            pick locale "Flyttingen kunne ikke brukes" "The move could not be used"

        "driver" ->
            pick locale "Sjåfør" "Driver"

        "vehicle" ->
            pick locale "Bil" "Vehicle"

        "status" ->
            pick locale "Status" "Status"

        "stops" ->
            pick locale "Stopp" "Stops"

        "load" ->
            pick locale "Last" "Load"

        "shift" ->
            pick locale "Skift" "Shift"

        "confirmed" ->
            pick locale "bekreftet" "confirmed"

        "planned" ->
            pick locale "planlagt" "planned"

        "noShift" ->
            pick locale "ikke koblet" "not linked"

        "late" ->
            pick locale "Forsinket" "Late"

        "slack" ->
            pick locale "Slakk" "Slack"

        "retry" ->
            pick locale "Prøv igjen" "Try again"

        "menu" ->
            pick locale "Handlinger for kortet" "Card actions"

        "openMenu" ->
            pick locale "Åpne" "Open"

        _ ->
            key


{-| The board's accessible name: the board and the day's depot.
-}
boardLabel : Locale -> String -> String -> String
boardLabel locale board depot =
    board ++ " " ++ pick locale "for" "for" ++ " " ++ depot


{-| A column title of board B: the route, its free capacity and the least slack.
-}
columnTitle : Locale -> String -> Maybe Int -> Maybe Int -> String
columnTitle locale code freeG slackMin =
    String.join " - "
        (code
            :: freeText locale freeG
            :: (case slackMin of
                    Just m ->
                        [ String.fromInt m ++ " min " ++ pick locale "slakk" "slack" ]

                    Nothing ->
                        []
               )
        )


freeText : Locale -> Maybe Int -> String
freeText locale freeG =
    case freeG of
        Just g ->
            String.fromInt (g // 1000) ++ " kg " ++ pick locale "ledig" "free"

        Nothing ->
            word locale "noVehicle"


stopsText : Locale -> Int -> Int -> String
stopsText locale done total =
    String.fromInt done ++ "/" ++ String.fromInt total ++ " " ++ pick locale "stopp" "stops"


loadText : Locale -> Int -> String
loadText locale pct =
    pick locale "Last " "Load " ++ String.fromInt pct ++ " %"


{-| Minutes behind when a stop is late, else the slack.
-}
paceText : Locale -> Int -> Maybe Int -> String
paceText locale lateMin slackMin =
    if lateMin > 0 then
        String.fromInt lateMin ++ " min " ++ pick locale "etter planen" "behind"

    else
        case slackMin of
            Just m ->
                String.fromInt m ++ " min " ++ pick locale "foran" "ahead"

            Nothing ->
                ""


{-| The state machine's own refusal, before a request is sent.
-}
refusedMove : Locale -> String -> String -> String -> String
refusedMove locale code from to =
    if from == to then
        pick locale "Rutene står sortert etter kode." "Routes stay sorted by code."

    else
        pick locale
            ("Rute " ++ code ++ " er " ++ String.toLower (statusWord locale from) ++ " og kan ikke gå til " ++ String.toLower (statusWord locale to) ++ ".")
            ("Route " ++ code ++ " is " ++ String.toLower (statusWord locale from) ++ " and cannot go to " ++ String.toLower (statusWord locale to) ++ ".")


statusWord : Locale -> String -> String
statusWord locale status =
    case status of
        "draft" ->
            pick locale "Utkast" "Draft"

        "published" ->
            pick locale "Publisert" "Published"

        "loading" ->
            pick locale "Lasting" "Loading"

        "out" ->
            pick locale "Ute" "Out"

        _ ->
            pick locale "Fullført" "Completed"


addedMessage : Locale -> String -> String -> Int -> Int -> Int -> String
addedMessage locale number code position addedMin late =
    let
        sign =
            if addedMin >= 0 then
                "+" ++ String.fromInt addedMin

            else
                String.fromInt addedMin
    in
    pick locale
        ("Satt inn " ++ number ++ " på " ++ code ++ " som stopp " ++ String.fromInt position ++ ", " ++ sign ++ " min, " ++ String.fromInt late ++ " sene")
        ("Inserted " ++ number ++ " on " ++ code ++ " as stop " ++ String.fromInt position ++ ", " ++ sign ++ " min, " ++ String.fromInt late ++ " late")


movedMessage : Locale -> String -> String -> String
movedMessage locale number code =
    pick locale ("Flyttet " ++ number ++ " til " ++ code) ("Moved " ++ number ++ " to " ++ code)


removedMessage : Locale -> String -> String -> String
removedMessage locale number code =
    pick locale ("Tok " ++ number ++ " av " ++ code) ("Took " ++ number ++ " off " ++ code)


undoneMessage : Locale -> String -> String
undoneMessage locale number =
    pick locale ("Angret flyttingen av " ++ number) ("Undid the move of " ++ number)
