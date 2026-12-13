module Klar.Chart.Heatmap exposing (heatmap, heatmapBody)

{-| Heat map: a grid of rows and columns, each cell colored by its value.

This is the scaffold (slice S1): the states, the text alternative and the hidden
data table are drawn, the grid itself is an empty placeholder until the drawing is
built.

-}

import Html exposing (Html)
import Klar.Chart.Config exposing (configure, heightOf)
import Klar.Chart.Numbers exposing (formatValue)
import Klar.Chart.Shared exposing (dataTable, header, plotFrame, shell, withState)
import Klar.Chart.Texts exposing (summaryLine, texts)
import Klar.Chart.Types exposing (Attribute, Config, Grid(..))
import Klar.Internal as Internal


heatmap : List (Attribute msg) -> Grid -> Html msg
heatmap attributes (Grid value) =
    let
        config =
            configure attributes

        hasData =
            not (List.isEmpty value.rows)
                && not (List.isEmpty value.columns)
                && List.any (List.any (\cell -> cell /= Nothing)) value.cells
    in
    withState config "heatmap" (heightOf config 220) hasData (\() -> heatmapBody config (Grid value))


heatmapBody : Config msg -> Grid -> Html msg
heatmapBody config (Grid value) =
    let
        t =
            texts config.locale

        columnCount =
            List.length value.columns

        -- a row shorter than the columns is padded with gaps
        padded cells =
            List.take columnCount (cells ++ List.repeat columnCount Nothing)

        cellsOf index =
            value.cells |> List.drop index |> List.head |> Maybe.withDefault [] |> padded

        rows =
            value.rows
                |> List.indexedMap
                    (\index name ->
                        name
                            :: List.map
                                (\cell ->
                                    case cell of
                                        Just v ->
                                            formatValue config v

                                        Nothing ->
                                            t.noValue
                                )
                                (cellsOf index)
                    )
    in
    shell config
        "heatmap"
        []
        [ header config
        , plotFrame config
            (heightOf config 220)
            40
            (summaryLine config t.heatmap (List.length value.rows) columnCount)
            (Html.div [ Internal.cls [ "klar-chart__plot" ] ] [])
            []
            []
        , dataTable config (t.row :: value.columns) rows
        ]
