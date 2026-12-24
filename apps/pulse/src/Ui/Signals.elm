module Ui.Signals exposing (comboView, data, deployCounts, lineView, nowOf, pickedAt)

{-| Charts of the metric query (plan 5.1): the points of a query as a `Chart.Data`, the previous period as a
dashed series, and the deploys per bucket for the bars of the latency chart. The step table is on the
server (`TimeRange.stepSeconds`); a chart never gets more than 200 points.
-}

import Api.Catalogue exposing (Deploy)
import Api.Telemetry exposing (Query, Series)
import Html exposing (Html)
import Klar.Chart as Chart
import Klar.Format as Format
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Time


{-| The settings' now: the server's clock plus the offset Main keeps.
-}
nowOf : Settings -> Time.Posix
nowOf settings =
    Settings.now settings |> Maybe.withDefault (Time.millisToPosix 0)


seriesOf : String -> Series -> List Chart.Series
seriesOf suffix s =
    Chart.seriesMaybe s.name s.values
        :: (if List.isEmpty s.compare then
                []

            else
                [ Chart.seriesMaybe (s.name ++ " (" ++ suffix ++ ")") s.compare |> Chart.dashed ]
           )


data : String -> Query -> Chart.Data
data suffix q =
    Chart.byTime q.times (List.concatMap (seriesOf suffix) q.series)


{-| Deploys per bucket: how many started in `[t, t + step)`.
-}
deployCounts : Int -> List Time.Posix -> List Deploy -> List Float
deployCounts stepSeconds times deploys =
    let
        ats =
            List.map (.at >> Time.posixToMillis) deploys
    in
    List.map
        (\t ->
            let
                from =
                    Time.posixToMillis t
            in
            ats |> List.filter (\at -> at >= from && at < from + stepSeconds * 1000) |> List.length |> toFloat
        )
        times


{-| The click on a point of a chart (its index) as the middle of its bucket in Unix ms, for `TimeRange.narrow`.
-}
pickedAt : Remote Query -> Int -> Maybe Int
pickedAt remote index =
    Remote.toMaybe remote
        |> Maybe.andThen (\q -> List.drop index q.times |> List.head |> Maybe.map (\t -> Time.posixToMillis t + q.step * 500))


picking : Maybe (Int -> msg) -> List (Chart.Attribute msg)
picking onPick =
    case onPick of
        Just toMsg ->
            [ Chart.onSelect toMsg ]

        Nothing ->
            []


lineView : Settings -> { id : String, title : String, unit : String, retry : msg, onPick : Maybe (Int -> msg) } -> String -> Remote Query -> Html msg
lineView settings config suffix remote =
    Chart.lineRemote
        ([ Chart.id config.id
         , Chart.title config.title
         , Chart.ariaLabel config.title
         , Chart.unit config.unit
         , Chart.height 220
         , Chart.onRetry config.retry
         , Chart.settings settings
         ]
            ++ (if config.unit == "%" then
                    [ Chart.valueFormat (Format.decimal (Settings.locale settings) 2) ]

                else
                    -- requests are whole numbers: the chart's own format draws them without decimals
                    []
               )
            ++ picking config.onPick
        )
        (Remote.map (data suffix) remote)


{-| The latency chart: the p95 line, with the deploys of the same buckets as bars on the second axis.
-}
comboView : Settings -> { id : String, title : String, unit : String, deploysLabel : String, retry : msg, onPick : Maybe (Int -> msg) } -> String -> Remote Query -> List Deploy -> Html msg
comboView settings config suffix remote deploys =
    Chart.comboRemote
        ([ Chart.id config.id
         , Chart.title config.title
         , Chart.ariaLabel config.title
         , Chart.unit config.unit
         , Chart.height 220
         , Chart.secondaryYMin 0
         , Chart.onRetry config.retry
         , Chart.settings settings
         ]
            ++ picking config.onPick
        )
        (Remote.map
            (\q ->
                Chart.byTime q.times
                    (List.concatMap (seriesOf suffix) q.series
                        ++ [ Chart.series config.deploysLabel (deployCounts q.step q.times deploys) |> Chart.asBars |> Chart.secondaryAxis ]
                    )
            )
            remote
        )
