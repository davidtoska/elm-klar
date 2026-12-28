module Copy.Trail exposing (sentence)

{-| The sentences of the audit log and the history of a record. The server stores them in English,
each built from a fixed phrase and the record's own names; a Norwegian reader gets the phrase in
Norwegian and the names as they are. A sentence without a known phrase is shown as stored.
-}

import Copy
import Copy.Change as Change
import Copy.Driver as Driver
import Copy.Drivers as Drivers
import Copy.Exceptions as Exceptions
import Copy.Routes as Routes
import Klar.Date as Date
import Klar.Locale as Locale exposing (Locale)


sentence : Locale -> String -> String
sentence locale stored =
    let
        text =
            String.split " " stored |> oneDay |> List.map (Change.dateWord locale) |> String.join " "
    in
    if String.startsWith "Bulk " text then
        bulk locale text

    else if locale /= Locale.nb then
        String.words text |> List.foldl codeWord [] |> List.reverse |> String.join " "

    else
        case List.filter (\( english, _ ) -> String.startsWith english text) phrases |> List.head of
            Just ( english, norwegian ) ->
                norwegian ++ (String.dropLeft (String.length english) text |> joined |> moved locale)

            Nothing ->
                absence locale text |> Maybe.withDefault (counted text)


{-| "2026-12-18 to 2026-12-18" is one day, and is written as one.
-}
oneDay : List String -> List String
oneDay words =
    case words of
        from :: "to" :: until :: rest ->
            if from == until && Date.fromIso from /= Nothing then
                from :: oneDay rest

            else
                from :: oneDay ("to" :: until :: rest)

        first :: rest ->
            first :: oneDay rest

        [] ->
            []


{-| The stored sentence is English already, except for the server's own codes in it: "Failed:
nobodyHome" and "... as newAttempt". A code is a word with a capital or a line inside it.
-}
codeWord : String -> List String -> List String
codeWord text before =
    let
        rest =
            String.dropLeft 1 text

        isCode =
            Char.isLower (String.uncons text |> Maybe.map Tuple.first |> Maybe.withDefault ' ')
                && String.all (\c -> Char.isAlpha c || c == '_') text
                && String.any (\c -> Char.isUpper c || c == '_') rest

        name =
            codeName Locale.en text
    in
    if not isCode || name == text then
        text :: before

    else if List.head before |> Maybe.map (String.endsWith ":") |> Maybe.withDefault True then
        name :: before

    else
        String.toLower name :: before


{-| "Route R1: draft to published" ends with two status codes.
-}
moved : Locale -> String -> String
moved locale rest =
    case String.split ": " rest of
        [ name, change ] ->
            case String.split " to " change of
                [ from, to ] ->
                    name ++ ": " ++ codeName locale from ++ " til " ++ codeName locale to

                _ ->
                    name ++ ": " ++ codeName locale change

        _ ->
            case ( String.split " is now " rest, String.split " as " rest ) of
                ( [ name, state ], _ ) ->
                    name ++ " er nå " ++ (Drivers.shiftStatus locale state |> String.toLower)

                ( _, [ name, resolution ] ) ->
                    name ++ ": " ++ codeName locale resolution

                _ ->
                    codeName locale rest


{-| The word for a code at the end of a sentence, whichever list it is from.
-}
codeName : Locale -> String -> String
codeName locale code =
    [ Routes.statusName, Routes.stopStatus, Exceptions.resolutionName, Driver.failureReason, Copy.status, Copy.role ]
        |> List.map (\words -> words locale code)
        |> List.filter ((/=) code)
        |> List.head
        |> Maybe.withDefault code


{-| "Absence (vacation) for Ola, 2026-12-14 to 2026-12-18": the kind and the "to" between the days.
-}
absence : Locale -> String -> Maybe String
absence locale text =
    case ( String.split " (" text, String.split ") for " text ) of
        ( [ verb, rest ], [ _, tail ] ) ->
            if List.member verb [ "Absence", "Removed absence" ] then
                Just
                    ((if verb == "Absence" then
                        "Fravær ("

                      else
                        "Fjernet fravær ("
                     )
                        ++ Drivers.kindName locale (String.split ")" rest |> List.head |> Maybe.withDefault "")
                        ++ ") for "
                        ++ String.replace " to " " til " tail
                    )

            else
                Nothing

        _ ->
            Nothing


{-| "Bulk setDueOn: 3 changed, 1 skipped" of the orders list.
-}
bulk : Locale -> String -> String
bulk locale text =
    case String.words text of
        [ _, action, changed, _, skipped, _ ] ->
            Copy.pick locale "Samlet endring, " "Bulk change, "
                ++ Change.bulkAction locale (String.replace ":" "" action)
                ++ ": "
                ++ changed
                ++ Copy.pick locale " endret, " " changed, "
                ++ skipped
                ++ Copy.pick locale " hoppet over" " skipped"

        _ ->
            text


joined : String -> String
joined rest =
    List.foldl (\( english, norwegian ) text -> String.replace english norwegian text) rest links


links : List ( String, String )
links =
    [ ( " with ", " med " )
    , ( " rows", " rader" )
    , ( " on route ", " på rute " )
    , ( " to route ", " til rute " )
    , ( " to stop ", " til stopp " )
    , ( " left the depot", " forlot depotet" )
    , ( " is being loaded", " lastes" )
    , ( " (exception ", " (avvik " )
    , ( " fields)", " felt)" )
    , ( " (bulk)", " (samlet)" )
    , ( " from a standing order", " fra en fast ordre" )
    , ( " (minor defect)", " (mindre feil)" )
    , ( " (unsafe defect)", " (ikke trygt å kjøre)" )
    , ( " from the vehicle check of route ", " fra kontrollen av kjøretøyet på rute " )
    ]


{-| Sentences that start with a verb and a number, or with a number.
-}
counted : String -> String
counted text =
    case String.words text of
        "Imported" :: n :: "orders" :: "from" :: rest ->
            String.join " " ("Importerte" :: n :: "ordrer fra" :: rest)

        "Corrected" :: n :: "rows" :: "of" :: rest ->
            String.join " " ("Rettet" :: n :: "rader i" :: rest)

        "Confirmed" :: n :: "shifts," :: days ->
            "Bekreftet " ++ n ++ " skift, " ++ String.replace " to " " til " (String.join " " days)

        "Built" :: n :: "draft" :: "routes" :: "for" :: rest ->
            String.join " " ("Bygget" :: n :: "ruteutkast for" :: rest) |> String.replace "orders left" "ordrer igjen"

        done :: "of" :: all :: "parcels" :: "delivered" :: [] ->
            String.join " " [ done, "av", all, "kolli levert" ]

        done :: "of" :: all :: "parcels" :: "collected" :: [] ->
            String.join " " [ done, "av", all, "kolli hentet" ]

        words ->
            case List.reverse words of
                "in" :: "signed" :: name ->
                    String.join " " (List.reverse name ++ [ "logget inn" ])

                "out" :: "signed" :: name ->
                    String.join " " (List.reverse name ++ [ "logget ut" ])

                _ ->
                    text


phrases : List ( String, String )
phrases =
    [ ( "Created order ", "Opprettet ordre " )
    , ( "Edited order ", "Endret ordre " )
    , ( "Order ", "Ordre " )
    , ( "Created by ", "Opprettet av " )
    , ( "Edited by ", "Endret av " )
    , ( "Put on route ", "Satt på rute " )
    , ( "Taken off route ", "Tatt av rute " )
    , ( "Returned to the sender", "Returnert til avsenderen" )
    , ( "Received by ", "Mottatt av " )
    , ( "Failed: ", "Mislykket: " )
    , ( "Credit ", "Kreditt " )
    , ( "Published route ", "Publiserte rute " )
    , ( "Created route ", "Opprettet rute " )
    , ( "Suggested route ", "Foreslo rute " )
    , ( "Changed route ", "Endret rute " )
    , ( "Changed crew of route ", "Endret mannskap på rute " )
    , ( "Changed the stops of route ", "Endret stoppene på rute " )
    , ( "Moved stops from route ", "Flyttet stopp fra rute " )
    , ( "Put an order on route ", "Satte en ordre på rute " )
    , ( "Took an order off route ", "Tok en ordre av rute " )
    , ( "Deleted draft route ", "Slettet ruteutkast " )
    , ( "Checked the vehicle of route ", "Kontrollerte kjøretøyet på rute " )
    , ( "Reported a problem on route ", "Meldte et problem på rute " )
    , ( "Saw the changes of route ", "Så endringene på rute " )
    , ( "Copied ", "Kopierte " )
    , ( " shifts from the week of ", " vakter fra uken som starter " )
    , ( " to the week of ", " til uken som starter " )
    , ( "Added a note to order ", "La et notat på ordre " )
    , ( "Added a note to exception ", "La et notat på avvik " )
    , ( "Created standing order for ", "Opprettet fast ordre for " )
    , ( "Changed standing order for ", "Endret fast ordre for " )
    , ( "Stopped standing order for ", "Stoppet fast ordre for " )
    , ( "Closed out route ", "Gjorde opp rute " )
    , ( "Route ", "Rute " )
    , ( "Created customer ", "Opprettet kunde " )
    , ( "Edited customer ", "Endret kunde " )
    , ( "Deactivated customer ", "Deaktiverte kunde " )
    , ( "Created driver ", "Opprettet sjåfør " )
    , ( "Edited driver ", "Endret sjåfør " )
    , ( "Deactivated driver ", "Deaktiverte sjåfør " )
    , ( "Created vehicle ", "Opprettet kjøretøy " )
    , ( "Edited vehicle ", "Endret kjøretøy " )
    , ( "Retired vehicle ", "Tok kjøretøy ut av drift " )
    , ( "Created maintenance plan ", "Opprettet vedlikeholdsplan " )
    , ( "Edited maintenance plan ", "Endret vedlikeholdsplan " )
    , ( "Created work order ", "Opprettet arbeidsordre " )
    , ( "Edited work order ", "Endret arbeidsordre " )
    , ( "Acknowledged exception ", "Bekreftet avvik " )
    , ( "Assigned exception ", "Tildelte avvik " )
    , ( "Resolved exception ", "Løste avvik " )
    , ( "Resolved ", "Løste " )
    , ( "Confirmed shift of ", "Bekreftet skiftet til " )
    , ( "Planned a shift for ", "Planla et skift for " )
    , ( "Changed the shift of ", "Endret skiftet til " )
    , ( "Deleted the shift of ", "Slettet skiftet til " )
    , ( "Shift of ", "Skift for " )
    , ( "Arrived at stop ", "Kom fram til stopp " )
    , ( "Arrived at ", "Kom fram til " )
    , ( "Added proof ", "La til kvittering " )
    , ( "Removed proof from stop ", "Fjernet kvittering fra stopp " )
    , ( "Stop ", "Stopp " )
    , ( "Uploaded ", "Lastet opp " )
    , ( "Discarded ", "Forkastet " )
    , ( "Created user ", "Opprettet bruker " )
    , ( "Edited user ", "Endret bruker " )
    , ( "Deactivated user ", "Deaktiverte bruker " )
    , ( "Reactivated user ", "Aktiverte bruker " )
    , ( "Set a new password for ", "Satte nytt passord for " )
    , ( "Failed sign-in for ", "Mislykket innlogging for " )
    , ( "Switched from ", "Byttet fra " )
    , ( "Changed preferences", "Endret innstillinger" )
    , ( "Changed interface settings", "Endret visningsvalg" )
    , ( "Changed own password", "Byttet eget passord" )
    , ( "Saved views of ", "Lagret visninger av " )
    , ( "Preferences changed", "Innstillingene er endret" )
    , ( "Saved views changed: ", "Lagrede visninger endret: " )
    ]
