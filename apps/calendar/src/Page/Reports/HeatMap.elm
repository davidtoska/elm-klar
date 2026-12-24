module Page.Reports.HeatMap exposing (view)

{-| How much of each weekday and hour is booked, of all rooms of a report or of one room.
-}

import Api.Reports exposing (Heat)
import Context exposing (Context)
import Copy.Reports as Copy
import Html exposing (Html)
import Klar.Chart as Chart
import Klar.Format as Format
import Klar.Locale as Locale


view : Context -> String -> Heat -> Html msg
view ctx id heat =
    let
        l =
            Context.locale ctx

        -- The scale ends at the busiest hour, in whole tens: rooms that are seldom booked have a pattern too.
        busiest =
            List.concatMap (.cells >> List.filterMap identity) heat.days |> List.maximum |> Maybe.withDefault 0

        top =
            toFloat (max 1 (ceiling (busiest * 10))) / 10
    in
    Chart.heatmap
        [ Chart.id id
        , Chart.title (Copy.heat l)
        , Chart.description (Copy.heatHelp l)
        , Chart.range 0 top
        , Chart.valueFormat (Format.percent l 0)
        , Chart.valueLabels
        , Chart.emptyText (Copy.noRooms l)
        , Chart.settings ctx.settings
        ]
        (Chart.grid
            { rows = List.map (.weekday >> Locale.weekdayShort l) heat.days
            , columns = List.map (\hour -> String.padLeft 2 '0' (String.fromInt hour) ++ ":00") heat.hours
            , cells = List.map .cells heat.days
            }
        )
