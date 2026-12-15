module Klar.Chart.Heatmap exposing (cellsInside, gridRange, gridTrend, heatmap, heatmapBody, stepOf)

{-| Heat map: a grid of rows and columns, each cell colored by its value.

The cells are a CSS grid with the row names on the left and the column names on top.
Each cell has one of seven color steps; a gap is hatched and read as "No value".

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar.Chart.Colors exposing (toneClass)
import Klar.Chart.Config exposing (configure, heightOf, zoneFor)
import Klar.Chart.Keys as Keys exposing (Keys)
import Klar.Chart.Numbers exposing (formatLabel, formatValue, pct)
import Klar.Chart.Preparation exposing (labelledIndexes)
import Klar.Chart.Shared exposing (dataTable, header, legendView, plotFrameWithTrend, shell, trendNote, withState, xLabel)
import Klar.Chart.Texts exposing (gridSummaryLine, stateCountSentence, texts, trendSentence, valueIn)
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


{-| The color step, 0 (lightest) to 6 (darkest), of a value on a scale. The scale
is cut in seven equal parts; a value outside it takes the nearest end step, and
a scale without width (constant data) uses the middle step.
-}
stepOf : { lo : Float, hi : Float } -> Float -> Int
stepOf scale v =
    if scale.hi <= scale.lo || isNaN v || isInfinite v then
        3

    else
        clamp 0 6 (floor ((v - scale.lo) / (scale.hi - scale.lo) * 7))


{-| The class of a color step.
-}
stepClass : Int -> String
stepClass step =
    case step of
        0 ->
            "klar-chart-h0"

        1 ->
            "klar-chart-h1"

        2 ->
            "klar-chart-h2"

        3 ->
            "klar-chart-h3"

        4 ->
            "klar-chart-h4"

        5 ->
            "klar-chart-h5"

        _ ->
            "klar-chart-h6"


{-| The trend note of a heat map: its lowest and its highest cell, each with its
row and column ("Low 2 (Tue · Morning), high 12 (Tue · Evening)."). The first of
equal values, row by row, wins. Nothing for a grid without values.
-}
gridTrend : Config msg -> Grid -> Maybe String
gridTrend config (Grid value) =
    let
        known =
            List.map2
                (\rowName row ->
                    List.map2 (\columnName entry -> Maybe.map (\v -> ( rowName ++ " · " ++ columnName, v )) entry) value.columns row
                        |> List.filterMap identity
                )
                value.rows
                value.cells
                |> List.concat

        extreme better =
            List.foldl
                (\( place, v ) found ->
                    case found of
                        Just ( _, best ) ->
                            if better v best then
                                Just ( place, v )

                            else
                                found

                        Nothing ->
                            Just ( place, v )
                )
                Nothing
                known

        written ( place, v ) =
            valueIn (stateWords config v) place
    in
    case ( extreme (<), extreme (>) ) of
        ( Just low, Just high ) ->
            Just
                (trendSentence config.locale
                    { name = ""
                    , ends = Nothing
                    , low = written low
                    , high = written high
                    , single = List.length known == 1
                    }
                )

        _ ->
            Nothing


{-| A value in words: its number as the tooltips write it, then the label of its
zone when the map has `thresholds` ("87 %, Critical"); only the label when the
number is written as nothing (a `valueFormat` that returns "", for a map of states
alone). A zone without a label adds nothing.
-}
stateWords : Config msg -> Float -> String
stateWords config v =
    let
        number =
            formatValue config v
    in
    case zoneFor config v of
        Just s ->
            if s.label == "" then
                number

            else if String.trim number == "" then
                s.label

            else
                number ++ ", " ++ s.label

        Nothing ->
            number


{-| The number of cells in each zone, in the order of the zones, for the trend
note ("Critical: 3 cells."); a zone without cells or without a label is left out.
-}
stateTrend : Config msg -> Grid -> List String
stateTrend config grid_ =
    let
        found =
            List.filterMap (zoneFor config) (cellsInside grid_)
    in
    config.thresholds
        |> List.filter (\s -> s.label /= "")
        |> List.filterMap
            (\s ->
                case List.length (List.filter (\c -> c == s) found) of
                    0 ->
                        Nothing

                    count ->
                        Just (stateCountSentence config.locale s.label count)
            )


heatmapBody : Config msg -> Grid -> Html msg
heatmapBody config (Grid value) =
    let
        t =
            texts config.locale

        columnCount =
            List.length value.columns

        rowCount =
            List.length value.rows

        -- a row shorter than the columns is padded with gaps
        padded row =
            List.take columnCount (row ++ List.repeat columnCount Nothing)

        cellsOf index =
            value.cells |> List.drop index |> List.head |> Maybe.withDefault [] |> padded

        ( lo, hi ) =
            gridRange config (Grid value)

        scale =
            { lo = lo, hi = hi }

        -- a value in words: its number, and its state when the map has states
        written v =
            stateWords config v

        rows =
            value.rows
                |> List.indexedMap
                    (\index name ->
                        name
                            :: List.map
                                (\entry ->
                                    case entry of
                                        Just v ->
                                            written v

                                        Nothing ->
                                            t.noValue
                                )
                                (cellsOf index)
                    )

        -- labels need room: skip the values in the cells when the grid is dense
        roomForLabels =
            config.valueLabels && columnCount <= 24 && rowCount <= 60

        cell rowIndex rowName columnIndex columnName maybeValue =
            let
                shown =
                    case maybeValue of
                        Just v ->
                            written v

                        Nothing ->
                            t.noValue

                tip =
                    rowName ++ " · " ++ columnName ++ ": " ++ shown

                colorOf v =
                    case zoneFor config v of
                        Just s ->
                            [ "klar-chart__cell--state", toneClass s.tone ]

                        Nothing ->
                            [ stepClass (stepOf scale v) ]

                inner =
                    case maybeValue of
                        Just v ->
                            Html.span
                                [ Internal.cls ("klar-chart__cell" :: colorOf v) ]
                                (if roomForLabels then
                                    [ Html.span [ Internal.cls [ "klar-chart__cell-value", "klar-tabular" ] ] [ Html.text (formatLabel config v) ] ]

                                 else
                                    []
                                )

                        Nothing ->
                            Html.span [ Internal.cls [ "klar-chart__cell", "klar-chart__cell--gap" ] ] []
            in
            cellElement config keys columnCount columnIndex (rowIndex * columnCount + columnIndex) tip inner

        -- the arrow keys walk the cells row by row
        keys =
            Keys.keys config "heatmap" (rowCount * columnCount) (\() -> value.columns ++ List.concat rows)

        cells =
            value.rows
                |> List.indexedMap
                    (\rowIndex rowName ->
                        List.map3 (\columnIndex columnName maybeValue -> cell rowIndex rowName columnIndex columnName maybeValue)
                            (List.range 0 (columnCount - 1))
                            value.columns
                            (cellsOf rowIndex)
                    )
                |> List.concat

        rowSize =
            100 / toFloat (max 1 rowCount)

        columnSize =
            100 / toFloat (max 1 columnCount)

        everyRow =
            max 1 (ceiling (14 * toFloat rowCount / toFloat (heightOf config 220)))

        everyColumn =
            max 1 (ceiling (toFloat columnCount / toFloat (Maybe.withDefault 12 config.maxLabels)))

        rowLabels =
            labelledIndexes rowCount everyRow
                |> List.filterMap
                    (\i ->
                        value.rows
                            |> List.drop i
                            |> List.head
                            |> Maybe.map
                                (\name ->
                                    Html.span
                                        [ Internal.cls [ "klar-chart__ylabel" ]
                                        , Internal.styleVars [ ( "top", pct ((toFloat i + 0.5) * rowSize) ) ]
                                        , Attr.title name
                                        ]
                                        [ Html.text name ]
                                )
                    )

        columnLabels =
            labelledIndexes columnCount everyColumn
                |> List.filterMap
                    (\i ->
                        value.columns
                            |> List.drop i
                            |> List.head
                            |> Maybe.map (\name -> xLabel ((toFloat i + 0.5) * columnSize) (columnSize * toFloat everyColumn) name name)
                    )

        gutter =
            value.rows
                |> List.map String.length
                |> List.maximum
                |> Maybe.withDefault 3
                |> (\longest -> clamp 48 168 (longest * 7 + 10))

        plot =
            Html.div [ Internal.cls [ "klar-chart__plot" ] ]
                [ Html.div
                    [ Internal.cls [ "klar-chart__cells" ]
                    , Internal.styleVars [ ( "--klar-cols", String.fromInt columnCount ), ( "--klar-rows", String.fromInt rowCount ) ]
                    ]
                    cells
                ]

        trends =
            List.filterMap identity [ gridTrend config (Grid value) ] ++ stateTrend config (Grid value)

        legend =
            if config.legend == Just False then
                Html.text ""

            else if not (List.isEmpty config.thresholds) then
                legendView config.id
                    "bar"
                    (config.thresholds
                        |> List.filter (\s -> s.label /= "")
                        |> List.map
                            (\s -> { label = s.label, cls = toneClass s.tone, shape = "", detail = "", dashed = False, select = Nothing })
                    )

            else
                Html.div [ Internal.cls [ "klar-chart__scale", "klar-tabular" ] ]
                    [ Html.span [ Internal.cls [ "klar-chart__scale-end" ] ] [ Html.text (formatValue config lo) ]
                    , Html.span [ Internal.cls [ "klar-chart__scale-bar" ], Attr.attribute "aria-hidden" "true" ] []
                    , Html.span [ Internal.cls [ "klar-chart__scale-end" ] ] [ Html.text (formatValue config hi) ]
                    ]
    in
    shell config
        "heatmap"
        []
        [ header config
        , plotFrameWithTrend config
            keys
            trends
            (heightOf config 220)
            gutter
            (gridSummaryLine config rowCount columnCount)
            plot
            rowLabels
            columnLabels
        , legend
        , trendNote config keys trends
        , dataTable config (t.row :: value.columns) rows
        ]


{-| A cell: a button that sends its index counted row by row when the chart has
`onSelect`, otherwise a plain element with a native tooltip. The tooltip of a cell
in the first or last third of its row is aligned with the start or the end.
-}
cellElement : Config msg -> Keys -> Int -> Int -> Int -> String -> Html msg -> Html msg
cellElement config keys columnCount columnIndex flatIndex tip inner =
    let
        align =
            if 3 * columnIndex < columnCount - 1 then
                "klar-chart__slot--tip-start"

            else if 3 * columnIndex > 2 * (columnCount - 1) then
                "klar-chart__slot--tip-end"

            else
                ""
    in
    Keys.keyed keys tip (Maybe.map (\toMsg -> toMsg flatIndex) config.onSelect) <|
        case config.onSelect of
            Just toMsg ->
                Html.button
                    ([ Attr.type_ "button"
                     , Internal.cls [ "klar-chart__slot", "klar-chart__slot--button", align ]
                     , Events.onClick (toMsg flatIndex)
                     , Attr.attribute "aria-label" tip
                     , Attr.attribute "data-tip" tip
                     ]
                        ++ Keys.slotAttributes keys
                    )
                    [ inner ]

            Nothing ->
                if keys.on then
                    Html.div
                        [ Internal.cls [ "klar-chart__slot", align ]
                        , Attr.title tip
                        , Attr.attribute "data-keytip" tip
                        , Attr.attribute "aria-hidden" "true"
                        ]
                        [ inner ]

                else
                    Html.div [ Internal.cls [ "klar-chart__slot" ], Attr.title tip ] [ inner ]
