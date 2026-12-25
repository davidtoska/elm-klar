module Ui exposing
    ( Effect(..)
    , date
    , day
    , get
    , pageHeader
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
import Klar.AuditLog as AuditLog
import Klar.Date as Date
import Klar.Diff as Diff
import Klar.Format as Format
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


get : Settings -> String -> Decoder a -> (Result Api.Failure a -> msg) -> Cmd msg
get settings path decoder toMsg =
    Api.get (Context.language settings) path decoder toMsg


{-| Settle a load into its `Remote`; a 401 also asks to leave the session.
-}
settle : Remote a -> Result Api.Failure a -> ( Remote a, Effect )
settle old result =
    case result of
        Ok value ->
            ( Remote.settle old (Ok value), NoEffect )

        Err failure ->
            ( Remote.settle old (Err (Api.toProblem failure))
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )


{-| One row of a record's audit trail for `AuditLog`, with the fields it changed as a `Diff`.
-}
trailEntry : Locale -> Trail -> AuditLog.Entry Int
trailEntry locale trail =
    let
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
                    (\c -> { label = People.fieldName locale c.field, before = nonEmpty c.from, after = nonEmpty c.to })
                    trail.changes
                )
            )
            base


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
