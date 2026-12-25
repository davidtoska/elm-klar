module Trail exposing (changes, fields, sentence, summary)

{-| The words of the History tab and of the audit log: what a change did, field by field, and
the server's own short summaries, in the reader's language.
-}

import Api.Changes exposing (Change)
import Copy
import Copy.Names as Names
import Copy.NewTicket
import Copy.Sla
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
            { label = Names.field (Settings.locale settings) c.field
            , before = Maybe.map (value settings c.field) c.from
            , after = Maybe.map (value settings c.field) c.to
            }
        )


change : Settings -> Change -> String
change settings c =
    let
        l =
            Settings.locale settings

        shown side =
            Maybe.map (value settings c.field) side |> Maybe.withDefault (Copy.p l "ingen" "none")
    in
    case ( c.from, c.to ) of
        ( Nothing, Just _ ) ->
            Names.field l c.field ++ ": " ++ shown c.to

        _ ->
            Names.field l c.field ++ ": " ++ shown c.from ++ " → " ++ shown c.to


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

        _ ->
            if code == "true" then
                Copy.p l "ja" "yes"

            else if code == "false" then
                Copy.p l "nei" "no"

            else
                code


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
        String.words text
            |> List.map (\code -> Dict.get code preferences |> Maybe.map (\( nb, en ) -> Copy.p l nb en) |> Maybe.withDefault code)
            |> String.join ", "

    else
        Copy.p l
            (Dict.get action serverWords
                |> Maybe.withDefault []
                |> List.foldl (\( en, nb ) shown -> String.replace en nb shown) text
            )
            text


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


{-| The actions whose summary says no more than the action, or than the changes beside it.
-}
silent : List String
silent =
    [ "auth.login", "auth.logout", "ticket.takeNext", "ticket.snooze", "ticket.surveyLink", "user.password", "user.passwordReset", "user.profile", "attachment.remove", "automation.order", "sla.order", "demo.customerReply", "demo.newTicket" ]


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
        [ ( "ticket.reply", written )
        , ( "ticket.note", written )
        , ( "ticket.followers", [ ( "Followers", "Følgere" ) ] )
        , ( "ticket.rated", rated )
        , ( "demo.csat", rated )
        , ( "ticket.merge", [ ( "Merged", "Slått sammen" ), ( " into ", " inn i " ) ] )
        , ( "ticket.assist", [ ( " approved", " godkjent" ), ( " rejected", " avvist" ) ] )
        , ( "ticket.solveIncidents", [ ( " incidents solved", " hendelser løst" ) ] )
        , ( "ticket.bulk", [ ( " tickets", " saker" ), ( "Bulk", "Masseendring" ) ] )
        , ( "ticket.slaBreached", [ ( "First response is overdue", "Første svar er over fristen" ), ( "Resolution is overdue", "Løsningen er over fristen" ) ] )
        , ( "automation.create", rule )
        , ( "automation.update", rule )
        , ( "automation.delete", rule )
        , ( "article.restore", [ ( ", version ", ", versjon " ) ] )
        ]
