module Page.Shifts.Week exposing (dayName, times, view)

import Api.Shifts exposing (Week)
import Copy.Shifts as Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Time


times : Settings -> { a | start : Time.Posix, end : Time.Posix } -> String
times settings period =
    let
        zone =
            Settings.zone settings
    in
    Format.time zone period.start ++ "–" ++ Format.time zone period.end


{-| "Tuesday 8 December 2026". A shift is about the day of the week as much as the date.
-}
dayName : Locale -> Date -> String
dayName l date =
    Locale.weekdayLong l (Date.weekday date) ++ " " ++ Format.dateLong l date


shortDay : Locale -> Date -> String
shortDay l date =
    Locale.weekdayShort l (Date.weekday date) ++ " " ++ Format.dateShort l date


{-| The week of the queue: people by days, each cell a button to its day.
-}
view :
    { tableMsg : Table.Msg -> msg, showDay : Date -> msg, retry : msg }
    -> Settings
    -> { a | week : Remote Week, date : Maybe Date, table : Table.State Int }
    -> Html msg
view msgs settings state =
    let
        l =
            Settings.locale settings

        zone =
            Settings.zone settings

        week =
            Remote.toMaybe state.week

        shifts =
            Maybe.map .shifts week |> Maybe.withDefault []

        ofPerson person =
            List.filter (\s -> s.agentId == person.id) shifts

        minutes person =
            ofPerson person |> List.map (\s -> (Time.posixToMillis s.end - Time.posixToMillis s.start) // 60000) |> List.sum

        monday =
            Maybe.map .from week
                |> Maybe.map Just
                |> Maybe.withDefault (Maybe.map (Date.startOfWeek 1) state.date)

        dayColumn first offset =
            let
                date =
                    Date.addDays offset first
            in
            Table.custom (Table.columnId ("day" ++ String.fromInt offset))
                (shortDay l date)
                (\person ->
                    let
                        worked =
                            ofPerson person |> List.filter (\s -> Date.fromPosix zone s.start == date) |> List.map (times settings)
                    in
                    Button.view
                        [ Button.link
                        , Button.id ("shift-day-" ++ String.fromInt person.id ++ "-" ++ Date.toIso date)
                        , Button.onClick (msgs.showDay date)
                        , Button.ariaLabel (Copy.cell l person.name (dayName l date) worked)
                        , Button.settings settings
                        ]
                        (if List.isEmpty worked then
                            "–"

                         else
                            String.join ", " worked
                        )
                )
                [ Table.width 100 ]
    in
    Table.view msgs.tableMsg
        [ Table.columns
            (Table.text (Table.columnId "name") (Copy.agent l) .name [ Table.width 150 ]
                :: (Maybe.map (\first -> List.map (dayColumn first) (List.range 0 6)) monday |> Maybe.withDefault [])
                ++ [ Table.float (Table.columnId "hours") (Copy.hours l) 1 (\p -> toFloat (minutes p) / 60) [ Table.width 95 ] ]
            )
        , Table.remote (Remote.map (.agents >> List.sortBy (\p -> ( negate (min 1 (minutes p)), p.name ))) state.week)
        , Table.rowId Ids.int .id
        , Table.rowLabel .name
        , Table.unpaged
        , Table.ariaLabel
            (case week of
                Just w ->
                    Copy.weekOf l (Format.dateShort l w.from) (Format.dateShort l w.to)

                Nothing ->
                    Copy.thisWeek l
            )
        , Table.onRetry msgs.retry
        , Table.emptyState [ EmptyState.title (Copy.noOne l), EmptyState.settings settings ]
        , Table.settings settings
        ]
        state.table
