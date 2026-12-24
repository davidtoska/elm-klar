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
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Theme as Theme
import Time
import Ui
import Ui.Signals as Signals


{-| `narrow` is a panel of one column, with room for few times under it. `onPick` gets the index of the point that was chosen; only the charts over time have one.
-}
view : Settings -> { id : String, title : String, height : Int, narrow : Bool, query : Explore.Query, retry : msg, onPick : Int -> msg } -> Remote Query -> Html msg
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
            -- KLAR GAP: a label is as wide as its share of the axis, so the last of few runs out beside a wide chart and
            -- the page scrolls sideways: only the narrow charts ask for few, the wide ones for more than usual
            Chart.onSelect config.onPick
                :: (if config.narrow then
                        Chart.maxLabels 5 :: common

                    else
                        Chart.maxLabels 26 :: common
                   )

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
                    :: zoneTone query.metric latest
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


{-| The load a gauge shows, colored by how much is left.

KLAR GAP: `Chart.thresholds` on a gauge draws the borders of its zones as lines from under the middle to the arc,
across the number, so the zone is chosen here and given as `Chart.tone`.

-}
zoneTone : String -> Maybe Float -> List (Chart.Attribute msg)
zoneTone metric latest =
    if List.member metric [ "cpu", "memory", "saturation" ] then
        [ Chart.tone
            (case latest of
                Just value ->
                    if value > 90 then
                        Theme.Danger

                    else if value > 70 then
                        Theme.Warning

                    else
                        Theme.Success

                Nothing ->
                    Theme.Neutral
            )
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
