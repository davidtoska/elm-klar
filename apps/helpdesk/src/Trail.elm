module Trail exposing (changes, fields, sentence, summary)

{-| The words of the History tab and of the audit log: what a change did, field by field, and
the server's own short summaries, in the reader's language.
-}

import Api.Changes exposing (Change)
import Copy
import Copy.Customers
import Copy.Names as Names
import Copy.NewTicket
import Copy.Session
import Copy.Sla
import Copy.SlaAdmin
import Dict exposing (Dict)
import Fmt
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Time


{-| What a row says after its action: its summary, and what it changed.
-}
sentence : Settings -> { row | action : String, summary : String, changes : List Change } -> String
sentence settings row =
    summary (Settings.locale settings) row.action row.summary
        :: List.map (change settings) row.changes
        |> List.filter (not << String.isEmpty)
        |> String.join " · "


{-| Changes in one line, for a list.
-}
changes : Settings -> List Change -> String
changes settings =
    List.map (change settings) >> String.join " · "


{-| Changes as the fields of a `Klar.Diff`.
-}
fields : Settings -> List Change -> List { label : String, before : Maybe String, after : Maybe String }
fields settings =
    List.map
        (\c ->
            { label = fieldName (Settings.locale settings) c.field
            , before = side settings c.field c.from
            , after = side settings c.field c.to
            }
        )


{-| One side of a change, or nothing when there is nothing in it. A plan that is for every
subscription says so, as on its own page.
-}
side : Settings -> String -> Maybe String -> Maybe String
side settings field stored =
    if field == "matchPlan" && stored == Nothing then
        Just (Copy.p (Settings.locale settings) "Alle planer" "Any plan")

    else
        Maybe.map (value settings field) stored


{-| A field by its name. The targets of an SLA plan are stored as the priority and the clock.
-}
fieldName : Locale -> String -> String
fieldName l field =
    case String.split "." field of
        [ priority, clock ] ->
            Copy.priorityName l priority ++ ", " ++ (Dict.get clock clocks |> Maybe.map (\( nb, en ) -> Copy.p l nb en) |> Maybe.withDefault clock)

        _ ->
            Names.field l field


clocks : Dict String ( String, String )
clocks =
    Dict.fromList
        [ ( "firstResponse", ( "første svar", "first response" ) )
        , ( "nextResponse", ( "neste svar", "next response" ) )
        , ( "resolution", ( "løsning", "resolution" ) )
        ]


change : Settings -> Change -> String
change settings c =
    let
        l =
            Settings.locale settings

        shown stored =
            side settings c.field stored |> Maybe.withDefault (Copy.p l "ingen" "none")
    in
    case ( side settings c.field c.from, side settings c.field c.to ) of
        ( Nothing, Just _ ) ->
            fieldName l c.field ++ ": " ++ shown c.to

        ( Just _, Nothing ) ->
            if c.field == "membersRemoved" then
                fieldName l c.field ++ ": " ++ shown c.from

            else
                fieldName l c.field ++ ": " ++ shown c.from ++ " → " ++ shown c.to

        _ ->
            fieldName l c.field ++ ": " ++ shown c.from ++ " → " ++ shown c.to


{-| One side of a change: the codes in words, a moment as a date; the rest is text already.
-}
value : Settings -> String -> String -> String
value settings field code =
    let
        l =
            Settings.locale settings
    in
    case field of
        "status" ->
            Copy.statusName l code |> unless code (Names.articleStatus l code)

        "priority" ->
            Copy.priorityName l code

        "channel" ->
            Copy.NewTicket.channelName l code

        "waitingOn" ->
            Copy.Sla.waitingName l code

        "type" ->
            Names.ticketType l code

        "snoozedUntil" ->
            String.toInt code |> Maybe.map (Time.millisToPosix >> Fmt.dateTime settings) |> Maybe.withDefault code

        "role" ->
            Copy.Session.roleName l code

        "availability" ->
            Names.availability l code

        "color" ->
            Names.tagColor l code

        "plan" ->
            Copy.Customers.planName l code

        "matchPlan" ->
            Copy.Customers.planName l code

        "matchQueue" ->
            if code == "any" then
                Copy.p l "Alle køer" "Any queue"

            else
                code

        "locale" ->
            preference l code

        "mode" ->
            preference l code

        "density" ->
            preference l code

        "hours" ->
            -- "1 08:00-17:00, 2 08:00-17:00" as the page of the calendar says it
            case String.split ", " code |> List.map period |> all of
                Just periods ->
                    Copy.SlaAdmin.hours l periods

                Nothing ->
                    code

        _ ->
            if code == "true" || (code == "yes" && List.member field switches) then
                Copy.p l "ja" "yes"

            else if code == "false" || (code == "no" && List.member field switches) then
                Copy.p l "nei" "no"

            else if String.contains "." field then
                -- a target of an SLA plan, in minutes
                String.toInt code |> Maybe.map (Copy.SlaAdmin.duration l) |> Maybe.withDefault code

            else
                code


{-| One opening period as the server writes it: the number of the weekday and two times.
-}
period : String -> Maybe { weekday : Int, open : Int, close : Int }
period text =
    let
        minute time =
            case String.split ":" time |> List.map String.toInt of
                [ Just hour, Just rest ] ->
                    Just (hour * 60 + rest)

                _ ->
                    Nothing
    in
    case String.split " " text of
        [ day, times ] ->
            case String.split "-" times of
                [ open, close ] ->
                    Maybe.map3 (\d o c -> { weekday = d, open = o, close = c }) (String.toInt day) (minute open) (minute close)

                _ ->
                    Nothing

        _ ->
            Nothing


{-| Every value, or nothing when one is missing.
-}
all : List (Maybe a) -> Maybe (List a)
all =
    List.foldr (Maybe.map2 (::)) (Just [])


{-| The fields that are on or off. The server writes them as yes and no, which in another field
may be a word that somebody typed.
-}
switches : List String
switches =
    [ "active", "blocked", "internal", "restricted", "shared" ]


unless : String -> String -> String -> String
unless code other named =
    if named == code then
        other

    else
        named


{-| The summary the server wrote with the action. One that only repeats the action says
nothing; the server's own words in it are said in the reader's language, and a name (of a tag,
an article, a rule) is as it is.
-}
summary : Locale -> String -> String -> String
summary l action text =
    if List.member action silent || text == "Ticket updated" then
        ""

    else if action == "user.preferences" then
        -- a row from before the library kept the preferences
        String.words text |> List.map (preference l) |> String.join ", "

    else if action == "user.create" then
        -- an address and a role
        String.replace " admin, from the command line" (" admin " ++ Copy.p l "fra kommandolinjen" "from the command line") text
            |> String.split " "
            |> List.map (Copy.Session.roleName l)
            |> String.join " "

    else if action == "user.update" then
        -- the name; a row of an older version has the role
        Copy.Session.roleName l text

    else if action == "customer.import" || action == "customer.importCheck" then
        -- the name of the file is the person's own
        case List.reverse (String.split ": " text) of
            counts :: file ->
                String.join ": " (List.reverse (one (translated l imported counts) :: file))

            [] ->
                text

    else if action == "ticket.bulk" then
        List.foldl (\( code, nb, en ) shown -> String.replace ("Bulk " ++ code ++ ": ") (Copy.p l nb en ++ ": ") shown) text bulkActions
            |> String.replace " tickets" (Copy.p l " saker" " tickets")
            |> one

    else if List.member action counting then
        one (translated l (Dict.get action serverWords |> Maybe.withDefault []) text)

    else
        translated l (Dict.get action serverWords |> Maybe.withDefault []) text


{-| The actions whose summary is only counts, with nothing in it that a person wrote.
-}
counting : List String
counting =
    [ "ticket.reply", "ticket.note", "ticket.solveIncidents", "sla.recalculate", "attachment.upload" ]


{-| The server writes every count with a plural; one is one.
-}
one : String -> String
one text =
    List.foldl (\( many, single ) -> String.replace (" 1 " ++ many) (" 1 " ++ single))
        (" " ++ text)
        [ ( "tickets", "ticket" )
        , ( "saker", "sak" )
        , ( "active tickets", "active ticket" )
        , ( "aktive saker", "aktiv sak" )
        , ( "incidents", "incident" )
        , ( "hendelser", "hendelse" )
        , ( "customers", "customer" )
        , ( "kunder", "kunde" )
        , ( "rows", "row" )
        , ( "rader klare", "rad klar" )
        , ( "files", "file" )
        , ( "filer", "fil" )
        , ( "characters", "character" )
        , ( "bytes", "byte" )
        ]
        |> String.dropLeft 1


translated : Locale -> List ( String, String ) -> String -> String
translated l words text =
    Copy.p l (List.foldl (\( en, nb ) shown -> String.replace en nb shown) text words) text


imported : List ( String, String )
imported =
    [ ( " of ", " av " ), ( " rows ready", " rader klare" ), ( " customers", " kunder" ) ]


preference : Locale -> String -> String
preference l code =
    Dict.get code preferences |> Maybe.map (\( nb, en ) -> Copy.p l nb en) |> Maybe.withDefault code


{-| The language, appearance and density that a person chose: the codes and their words.
-}
preferences : Dict String ( String, String )
preferences =
    Dict.fromList
        [ ( "nb", ( "Norsk", "Norwegian" ) )
        , ( "en", ( "Engelsk", "English" ) )
        , ( "light", ( "lys", "light" ) )
        , ( "dark", ( "mørk", "dark" ) )
        , ( "system", ( "som maskinen", "as the computer" ) )
        , ( "compact", ( "tett", "compact" ) )
        , ( "normal", ( "normal tetthet", "normal density" ) )
        , ( "comfortable", ( "romslig", "comfortable" ) )
        ]


{-| What a bulk change did: its code and its words.
-}
bulkActions : List ( String, String, String )
bulkActions =
    [ ( "assign", "Tildelt", "Assigned" )
    , ( "roundRobin", "Fordelt på tur", "Assigned in turn" )
    , ( "status", "Status satt", "Status set" )
    , ( "priority", "Prioritet satt", "Priority set" )
    , ( "addTag", "Merke lagt til", "Tag added" )
    , ( "removeTag", "Merke fjernet", "Tag removed" )
    , ( "macro", "Makro brukt", "Macro applied" )
    ]


{-| The actions whose summary says no more than the action, or than the changes beside it.
-}
silent : List String
silent =
    [ "auth.login", "auth.logout", "ticket.takeNext", "ticket.snooze", "ticket.surveyLink", "user.password", "user.passwordReset", "user.profile", "attachment.remove", "automation.order", "sla.order", "preferences.update", "demo.customerReply", "demo.newTicket" ]


{-| The English words the server puts in a summary, and their Norwegian.
-}
serverWords : Dict String (List ( String, String ))
serverWords =
    let
        written =
            [ ( " characters", " tegn" ), ( " files", " filer" ) ]

        rated =
            [ ( "Simulated rating", "Simulert vurdering" ), ( "Rating", "Vurdering" ), ( " of ", " av " ) ]

        rule =
            [ ( "Created: ", "Opprettet: " ), ( "Edited: ", "Endret: " ), ( "Deleted: ", "Slettet: " ), ( "Switched on: ", "Slått på: " ), ( "Switched off: ", "Slått av: " ) ]
    in
    Dict.fromList
        [ ( "auth.failed", [ ( "Failed sign-in for ", "Mislykket innlogging for " ) ] )
        , ( "auth.switch", [ ( " to ", " til " ) ] )
        , ( "ticket.reply", written )
        , ( "ticket.note", written )
        , ( "ticket.followers", [ ( "Followers", "Følgere" ) ] )
        , ( "ticket.rated", rated )
        , ( "demo.csat", rated )
        , ( "ticket.merge", [ ( "Merged", "Slått sammen" ), ( " into ", " inn i " ) ] )
        , ( "ticket.assist", [ ( " approved", " godkjent" ), ( " rejected", " avvist" ) ] )
        , ( "ticket.solveIncidents", [ ( " incidents solved", " hendelser løst" ) ] )
        , ( "ticket.slaAtRisk", [ ( "A clock is about to run out", "En frist går snart ut" ) ] )
        , ( "sla.recalculate", [ ( "Recalculated ", "Regnet på nytt " ), ( " active tickets, ", " aktive saker, " ), ( " got new due times", " fikk nye frister" ) ] )
        , ( "attachment.upload", [ ( " bytes", " byte" ) ] )
        , ( "ticket.slaBreached", [ ( "First response is overdue", "Første svar er over fristen" ), ( "Resolution is overdue", "Løsningen er over fristen" ) ] )
        , ( "automation.create", rule )
        , ( "automation.update", rule )
        , ( "automation.delete", rule )
        , ( "article.restore", [ ( ", version ", ", versjon " ) ] )
        ]
