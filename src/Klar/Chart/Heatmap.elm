module Klar.Chart.Heatmap exposing (cellsInside, gridRange, heatmap, heatmapBody)

{-| Heat map: a grid of rows and columns, each cell colored by its value.

This is the scaffold (slice S1): the states, the text alternative and the hidden
data table are drawn, the grid itself is an empty placeholder until the drawing is
built.

-}

import Html exposing (Html)
import Klar.Chart.Config exposing (configure, heightOf)
import Klar.Chart.Numbers exposing (formatValue)
import Klar.Chart.Shared exposing (dataTable, header, plotFrame, shell, withState)
import Klar.Chart.Texts exposing (gridSummaryLine, texts)
import Klar.Chart.Types exposing (Attribute, Config, Grid(..))
import Klar.Internal as Internal


heatmap : List (Attribute msg) -> Grid -> Html msg
heatmap attributes (Grid value) =
    let
        config =
            configure attributes

        hasData =
            not (List.isEmpty (cellsInside (Grid value)))
    in
    withState config "heatmap" (heightOf config 220) hasData (\() -> heatmapBody config (Grid value))


{-| The values of the cells that lie inside the grid: in a row that has a name and
in a column that has a name. Cells beyond the rows or the columns are not drawn.
-}
cellsInside : Grid -> List Float
cellsInside (Grid value) =
    value.cells
        |> List.take (List.length value.rows)
        |> List.concatMap (List.take (List.length value.columns))
        |> List.filterMap identity


{-| The scale of the colors: `range` when it is set, otherwise the lowest and the
highest value inside the grid. A reversed `range` is swapped.
-}
gridRange : Config msg -> Grid -> ( Float, Float )
gridRange config grid_ =
    let
        values =
            cellsInside grid_

        lowest =
            Maybe.withDefault 0 (List.minimum values)

        highest =
            Maybe.withDefault 0 (List.maximum values)

        first =
            Maybe.withDefault lowest config.rangeMin

        second =
            Maybe.withDefault highest config.rangeMax
    in
    ( min first second, max first second )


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
            (gridSummaryLine config (List.length value.rows) columnCount)
            (Html.div [ Internal.cls [ "klar-chart__plot" ] ] [])
            []
            []
        , dataTable config (t.row :: value.columns) rows
        ]
