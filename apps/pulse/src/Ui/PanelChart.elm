module Ui.PanelChart exposing (view)

{-| One metric query drawn the way its panel says: the explorer and every panel of a dashboard. Each has its own
`Remote`, so its own skeleton, failure and "Try again".
-}

import Api.Telemetry exposing (Query, Series)
import Copy
import Copy.Dashboards as Copy
import Copy.Observe as Observe
import Explore
import Html exposing (Html)
import Klar.Chart as Chart
import Klar.Format as Format
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Theme as Theme
import Time
import Ui
import Ui.Signals as Signals


{-| `onPick` gets the index of the point that was chosen; only the charts over time have one.
-}
view : Settings -> { id : String, title : String, height : Int, query : Explore.Query, retry : msg, onPick : Int -> msg } -> Remote Query -> Html msg
view settings config remote =
    let
        l =
            Settings.locale settings

        query =
            config.query

        percent =
            List.member query.metric [ "error_rate", "cpu", "memory", "saturation" ]

        common =
            [ Chart.id config.id
            , Chart.title config.title
            , Chart.ariaLabel config.title
            , Chart.height config.height
            , Chart.unit (unit query.metric)
            , Chart.valueFormat (Format.decimal l (places query.metric))
            , Chart.emptyText (Copy.noServices l)
            , Chart.onRetry config.retry
            , Chart.settings settings
            ]

        overTime =
            Chart.onSelect config.onPick :: common

        cut =
            Remote.map (\q -> { q | series = Explore.chosen query.kind q.series }) remote

        data =
            Remote.map (Signals.data (Observe.previousSuffix l)) cut

        number pick =
            Remote.toMaybe remote |> Maybe.andThen (.series >> List.head) |> Maybe.andThen (.values >> pick)
    in
    case query.kind of
        "area" ->
            Chart.lineRemote (Chart.area :: overTime) data

        "bar" ->
            Chart.barRemote (Chart.stacked :: overTime) (withoutCompare cut)

        "stat" ->
            Stat.view
                [ Stat.id config.id
                , Stat.label config.title
                , Stat.onRetry config.retry
                , Stat.remote remote (statOf settings query)
                , Stat.settings settings
                ]

        "gauge" ->
            let
                latest =
                    Remote.toMaybe remote |> Maybe.andThen (.series >> List.head) |> Maybe.andThen (.values >> Explore.latest)
            in
            Chart.gaugeRemote
                (Chart.range 0
                    (if percent then
                        100

                     else
                        number (List.filterMap identity >> List.maximum) |> Maybe.withDefault 1 |> max 1
                    )
                    :: Chart.centerCaption (Copy.latestValue l)
                    :: zones l query.metric
                    ++ common
                )
                (Remote.map (always (Maybe.withDefault (0 / 0) latest)) remote)

        "heatmap" ->
            Chart.heatmapRemote common (Remote.map (heat settings) cut)

        "top" ->
            Chart.barRemote (Chart.horizontal :: Chart.valueLabels :: Chart.hideLegend :: common)
                (Remote.map (\q -> Chart.byCategory (List.map .name q.series) [ Chart.seriesMaybe (Copy.meanOver l) (List.map (.values >> Explore.mean) q.series) ]) cut)

        _ ->
            Chart.lineRemote overTime data


{-| Stacked parts add up to a whole, so the previous period has no place in the stack.
-}
withoutCompare : Remote Query -> Remote Chart.Data
withoutCompare remote =
    Remote.map (\q -> Signals.data "" { q | series = List.map (\s -> { s | compare = [] }) q.series }) remote


statOf : Settings -> Explore.Query -> Query -> List (Stat.Attribute msg)
statOf settings query answer =
    let
        l =
            Settings.locale settings

        values =
            List.head answer.series |> Maybe.map .values |> Maybe.withDefault []
    in
    case Explore.latest values of
        Just value ->
            [ Stat.decimal (places query.metric) value
            , Stat.unit (unit query.metric)
            , Stat.trend (List.filterMap identity values)
            , Stat.caption (Copy.latestValue l)
            ]

        Nothing ->
            [ Stat.value Copy.dash, Stat.caption (Copy.noServices l) ]


unit : String -> String
unit metric =
    case metric of
        "requests" ->
            "/min"

        "errors" ->
            "/min"

        "latency_p50" ->
            "ms"

        "latency_p95" ->
            "ms"

        _ ->
            "%"


places : String -> Int
places metric =
    case metric of
        "error_rate" ->
            2

        "errors" ->
            1

        "requests" ->
            0

        "latency_p50" ->
            0

        "latency_p95" ->
            0

        _ ->
            1


{-| The zones of a load gauge: how much is left decides the color and the word.
-}
zones : Locale -> String -> List (Chart.Attribute msg)
zones l metric =
    if List.member metric [ "cpu", "memory", "saturation" ] then
        [ Chart.thresholds
            [ { upTo = 70, label = Copy.loadNormal l, tone = Theme.Success }
            , { upTo = 90, label = Copy.loadHigh l, tone = Theme.Warning }
            , { upTo = 100, label = Copy.loadCritical l, tone = Theme.Danger }
            ]
        ]

    else
        []


{-| At most 24 columns: neighbouring steps are put together with their mean, or a week would be 168 slivers.
-}
heat : Settings -> Query -> Chart.Grid
heat settings answer =
    let
        per =
            (List.length answer.times + 23) // 24 |> max 1

        time at =
            if answer.step >= 3600 then
                Ui.timeText settings at

            else
                Settings.time settings at
    in
    Chart.grid
        { rows = List.map .name answer.series
        , columns = List.map time (every per answer.times)
        , cells = List.map (\s -> List.map Explore.mean (chunks per s.values)) answer.series
        }


every : Int -> List Time.Posix -> List Time.Posix
every n list =
    chunks n list |> List.filterMap List.head


chunks : Int -> List a -> List (List a)
chunks n list =
    if List.isEmpty list then
        []

    else
        List.take n list :: chunks n (List.drop n list)
