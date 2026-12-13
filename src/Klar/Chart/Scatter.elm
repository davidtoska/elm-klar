module Klar.Chart.Scatter exposing (scatter, scatterBody)

{-| Scatter and bubble chart: points on two numeric axes.

This is the scaffold (slice S1): the states, the text alternative and the hidden
data table are drawn, the plot itself is an empty placeholder until the drawing is
built.

-}

import Html exposing (Html)
import Klar.Chart.Config exposing (configure, heightOf)
import Klar.Chart.Data exposing (drawablePoints)
import Klar.Chart.Numbers exposing (formatValue, smartFormat)
import Klar.Chart.Shared exposing (dataTable, header, plotFrame, shell, withState)
import Klar.Chart.Texts exposing (summaryLine, texts)
import Klar.Chart.Types exposing (Attribute, Config, Point(..), PointSeries)
import Klar.Internal as Internal


scatter : List (Attribute msg) -> List PointSeries -> Html msg
scatter attributes seriesList =
    let
        config =
            configure attributes
    in
    withState config "scatter" (heightOf config 260) (pointCount seriesList > 0) (\() -> scatterBody config seriesList)


{-| The points that are drawn: those with a finite x and y.
-}
pointCount : List PointSeries -> Int
pointCount seriesList =
    List.length (drawablePoints seriesList)


scatterBody : Config msg -> List PointSeries -> Html msg
scatterBody config seriesList =
    let
        t =
            texts config.locale

        formatX v =
            case config.xValueFormat of
                Just format ->
                    format v

                Nothing ->
                    smartFormat config.locale v

        sizeHeader =
            case config.sizeLabel of
                Just text ->
                    t.size ++ " (" ++ text ++ ")"

                Nothing ->
                    t.size

        rows =
            drawablePoints seriesList
                |> List.map
                    (\n ->
                        let
                            (Point p) =
                                n.point
                        in
                        [ n.seriesName
                        , Maybe.withDefault "" p.label
                        , formatX p.x
                        , formatValue config p.y
                        , p.size |> Maybe.map (smartFormat config.locale) |> Maybe.withDefault "-"
                        ]
                    )
    in
    shell config
        "scatter"
        []
        [ header config
        , plotFrame config
            (heightOf config 260)
            40
            (summaryLine config t.scatter (List.length seriesList) (pointCount seriesList))
            (Html.div [ Internal.cls [ "klar-chart__plot" ] ] [])
            []
            []
        , dataTable config
            [ t.series, t.label, Maybe.withDefault t.x config.xAxisLabel, Maybe.withDefault t.y config.yAxisLabel, sizeHeader ]
            rows
        ]
