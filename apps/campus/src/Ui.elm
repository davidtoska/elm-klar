module Ui exposing
    ( Effect(..)
    , changed
    , date
    , day
    , ended
    , get
    , loadAgain
    , pageHeader
    , readDate
    , settle
    , statusTone
    , todayLine
    , trailEntry
    )

{-| Small helpers the page modules share: formatting, the page header and the answer of a
load. Nothing here knows a screen.
-}

import Api
import Api.People exposing (Trail)
import Context
import Copy.People as People
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.AuditLog as AuditLog
import Klar.Button as Button
import Klar.Date as Date
import Klar.Diff as Diff
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Time


{-| What a page asks of the application after an update.
-}
type Effect
    = NoEffect
    | Unauthorized
    | GoTo String
    | ReplaceUrl String
    | GoToAnnounce String String String
    | Notice String String
      -- something was not done: never in the green of a success
    | Caution String String
    | UndoNotice String String Int
    | ClearNotices


date : Settings -> String -> String
date settings iso =
    Date.fromIso iso
        |> Maybe.map (Format.date (Settings.locale settings))
        |> Maybe.withDefault iso


{-| The day a date text says, in either language's way of writing it: a chosen text of a `ConflictResolver` goes
back in the form.
-}
readDate : String -> Maybe Date.Date
readDate text =
    case String.split "." text of
        [ dayPart, month, year ] ->
            Date.fromIso (year ++ "-" ++ month ++ "-" ++ dayPart)

        _ ->
            Date.fromIso text


{-| The calendar day of a moment (milliseconds), in the school's time zone.
-}
day : Settings -> Int -> String
day settings millis =
    Format.date (Settings.locale settings) (Settings.toDate settings (Time.millisToPosix millis))


{-| "Monday 14 December" from the school's clock, never the browser's own date.
-}
todayLine : Settings -> String
todayLine settings =
    case Settings.today settings of
        Just today ->
            let
                locale =
                    Settings.locale settings

                number =
                    String.fromInt (Date.day today)
            in
            Locale.weekdayLong locale (Date.weekday today)
                ++ " "
                ++ (case Locale.toCode locale of
                        "nb" ->
                            number ++ "."

                        _ ->
                            number
                   )
                ++ " "
                ++ Locale.monthLong locale (Date.month today)

        Nothing ->
            ""


get : Settings -> String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get settings path decoder toMsg =
    Api.get (Context.language settings) path decoder toMsg


{-| Settle a load into its `Remote`; a 401 also asks to leave the session.
-}
settle : Remote a -> Result Remote.Problem a -> ( Remote a, Effect )
settle old result =
    ( Remote.settle old result, ended result )


{-| Asks to leave the session when an answer says that it is over.
-}
ended : Result Remote.Problem a -> Effect
ended result =
    case result of
        Err failure ->
            if KlarApi.sessionEnded failure then
                Unauthorized

            else
                NoEffect

        Ok _ ->
            NoEffect


{-| The value of a changed field: a day and an amount are stored as the server counts (`2026-12-14`, `100000` øre)
and written as the rest of the page writes them. The currency of an amount stands in the entry's sentence.
-}
changed : Settings -> String -> String -> String
changed settings field value =
    case ( String.endsWith "Minor" field, String.toInt value ) of
        ( True, Just amount ) ->
            Format.decimal (Settings.locale settings) 2 (toFloat amount / 100)

        _ ->
            date settings value


{-| One row of a record's audit trail for `AuditLog`, with the fields it changed as a `Diff`.
-}
trailEntry : Settings -> Trail -> AuditLog.Entry Int
trailEntry settings trail =
    let
        locale =
            Settings.locale settings

        base =
            AuditLog.entry { id = trail.id, actor = trail.user, action = trail.summary, at = Time.millisToPosix trail.at }

        nonEmpty text =
            if String.isEmpty text then
                Nothing

            else
                Just text
    in
    if List.isEmpty trail.changes then
        base

    else
        AuditLog.withDiff
            (Diff.fields
                (List.map
                    (\c -> { label = People.fieldName locale c.field, before = nonEmpty (changed settings c.field c.from), after = nonEmpty (changed settings c.field c.to) })
                    trail.changes
                )
            )
            base


{-| The way on after a late save was refused, for a form without a `ConflictResolver`: what is typed stays until the
person asks for the record as it is now. The button has the id `<name>-reload`; it goes away with its press, so the
page moves the focus to a field.
-}
loadAgain : Settings -> { name : String, onLoad : msg } -> Html msg
loadAgain settings { name, onLoad } =
    let
        text nb en =
            Locale.pick (Settings.locale settings) { nb = nb, en = en }
    in
    Layout.stack [ Layout.gap 2 ]
        [ Alert.view [ Alert.id (name ++ "-stale"), Alert.tone Theme.Warning, Alert.settings settings ]
            (text "Noen andre endret dette mens du hadde det åpent. Hent det på nytt for å gå videre; endringene dine her går tapt."
                "Someone else changed this while you had it open. Load it again to go on; your changes here are lost."
            )
        , Layout.row [] [ Button.view [ Button.secondary, Button.id (name ++ "-reload"), Button.onClick onLoad, Button.settings settings ] (text "Hent på nytt" "Load again") ]
        ]


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "active" ->
            Theme.Success

        "leave" ->
            Theme.Warning

        "admitted" ->
            Theme.Info

        "graduated" ->
            Theme.Info

        _ ->
            Theme.Neutral


pageHeader : { title : String, subtitle : String, back : Maybe ( String, String ), actions : List (Html msg), badges : List (Html msg) } -> Html msg
pageHeader config =
    PageHeader.view
        ([ PageHeader.title config.title ]
            ++ (if String.isEmpty config.subtitle then
                    []

                else
                    [ PageHeader.subtitle config.subtitle ]
               )
            ++ (case config.back of
                    Just ( href, label ) ->
                        [ PageHeader.backLink { href = href, label = label } ]

                    Nothing ->
                        []
               )
            ++ (if List.isEmpty config.actions then
                    []

                else
                    [ PageHeader.actions config.actions ]
               )
            ++ (if List.isEmpty config.badges then
                    []

                else
                    [ PageHeader.badges config.badges ]
               )
        )
