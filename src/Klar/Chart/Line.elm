module Klar.Chart.Line exposing (..)

{-| Line and area chart rendering from prepared series and axes.
-}

import Array exposing (Array)
import Html exposing (Html)
import Html.Lazy as Lazy
import Klar.Chart.Annotations as Annotations
import Klar.Chart.Axis exposing (axisWithReference, verticalTicks, yPos)
import Klar.Chart.Buckets as Buckets
import Klar.Chart.Config exposing (area, ariaLabel, categories, centerCaption, centerLabel, configure, dates, description, emptyText, height, heightOf, hideLegend, horizontal, id, includeZero, legend, locale, maxLabels, onRetry, onSelect, pointsOnHover, range, referenceValues, selectable, settings, showLegend, stacked, thresholds, title, tone, unit, valueFormat, valueLabels, width, yMax, yMin, zoneToneFor)
import Klar.Chart.Keys as Keys exposing (Keys)
import Klar.Chart.Masks exposing (maskUrl, polygonShape, polylineShape, ringPolygon)
import Klar.Chart.Numbers exposing (compact, dropTrailingZeros, firstJust, formatLabel, formatTick, formatValue, isWhole, missingOr, num, pct, percentText, roundTo, sanitize, smartFormat, stepDecimals, tickGutter, trimFraction)
import Klar.Chart.Preparation exposing (Placement, barTableRows, barTip, categoryAt, hasAnyValue, horizontalHeight, piecesOf, placement, prepare, runs, seriesTrends, shortAt, slotTip, spanAtIndex, tableRows, timeBridges, timeRuns, valueAt, xAtIndex)
import Klar.Chart.Shared exposing (categoryAxis, categoryElementAt, dataTable, defaultEnd, gridLine, header, legendIfWanted, legendView, maskLayer, plotFrameWithTrend, referenceTrend, referenceView, shell, slotAt, slotSpanAt, stateOf, timeAxis, trendNote, withState, withStateInside, yLabel)
import Klar.Chart.Texts exposing (summaryLine, texts)
import Klar.Chart.Types exposing (Attribute(..), Axis, Config, Data(..), LegendItem, PSeries, Piece, Prepared, Segment(..), Series(..), Slice, State(..), Texts)
import Klar.Date exposing (Date)
import Klar.Internal as Internal
import Klar.Locale exposing (Locale)
import Klar.Settings exposing (Settings)
import Time


line : List (Attribute msg) -> List Series -> Html msg
line attributes seriesList =
    let
        config =
            configure attributes

        prepared =
            prepare config seriesList
    in
    withState config "line" (heightOf config 220) (prepared.n > 0 && hasAnyValue prepared) (\() -> lineBody config seriesList prepared)


lineBody : Config msg -> List Series -> Prepared -> Html msg
lineBody config seriesList prepared =
    let
        t =
            texts config.locale

        valuesOf p =
            p.series
                |> List.concatMap (\s -> Array.toList s.values |> List.filterMap identity)

        -- the series as they are drawn: each on top of the ones before it when stacked
        drawn =
            if isStackedArea config then
                stackSeries prepared

            else
                prepared

        allValues =
            if isStackedArea config then
                valuesOf prepared ++ valuesOf drawn

            else
                valuesOf prepared

        axis =
            axisWithReference (verticalTicks (heightOf config 220)) (config.includeZero || config.area) config.yMin config.yMax (referenceValues config) allValues

        showPoints =
            not config.pointsOnHover && prepared.n <= 40

        n =
            prepared.n

        every =
            max 1 (ceiling (toFloat n / toFloat (Maybe.withDefault 12 config.maxLabels)))

        placed =
            placement config prepared

        xLabels =
            case placed of
                Just p ->
                    timeAxis p.ticks

                Nothing ->
                    categoryAxis n every (categoryAt prepared) (shortAt prepared)

        yLabels =
            List.map (\tick -> yLabel (yPos axis tick) (formatTick config axis tick)) axis.ticks

        label =
            summaryLine config t.line (List.length prepared.series) n

        -- Above `Buckets.threshold` categories the slots are one per bucket, each
        -- standing for one real category (see `Klar.Chart.Buckets`).
        slotIndexes =
            if Buckets.on n then
                Just (bucketSlots prepared placed)

            else
                Nothing

        tipOf =
            lineTip config prepared placed slotIndexes

        keys =
            case slotIndexes of
                Just indexes ->
                    Keys.keys config "line" (List.length indexes) (\() -> List.map tipOf indexes)

                Nothing ->
                    Keys.keys config "line" n (\() -> List.map tipOf (List.range 0 (n - 1)))

        trends =
            seriesTrends config True prepared
                ++ referenceTrend config (formatValue config)
                ++ Annotations.sentences config prepared placed
    in
    shell config
        "line"
        []
        [ header config
        , plotFrameWithTrend config
            keys
            trends
            defaultEnd
            (heightOf config 220)
            (tickGutter config axis)
            label
            (linePlotWith slotIndexes config keys axis prepared drawn placed showPoints)
            yLabels
            xLabels
        , legendIfWanted config "line" prepared
        , trendNote config keys trends
        , if config.showTable then
            -- Visible (showTable): drawn from the whole configuration, since the
            -- lazy tables below rebuild theirs from a few pieces and stay hidden.
            lineTableOf config prepared

          else if List.isEmpty config.times then
            Lazy.lazy8 lineTable
                seriesList
                config.categories
                config.dates
                config.valueFormat
                config.unit
                config.locale
                (isStackedArea config)
                (Maybe.withDefault "" (firstJust [ config.ariaLabel, config.title ]))

          else
            Lazy.lazy8 lineTimeTable
                seriesList
                config.times
                config.settings
                config.valueFormat
                config.unit
                config.locale
                (isStackedArea config)
                (Maybe.withDefault "" (firstJust [ config.ariaLabel, config.title ]))
        ]


{-| The hidden data table of a line chart, drawn through `Html.Lazy` on the pieces
of the configuration the table reads (the series, the categories, the dates, the
value format, the unit, the locale and the table's name). They are the application's
own values, so while the data in the model is the same, a new render skips building
and diffing up to a thousand rows. The table is rebuilt from them, so the markup is
the one `dataTable` always drew.
-}
lineTable : List Series -> List String -> List Date -> Maybe (Float -> String) -> String -> Locale -> Bool -> String -> Html msg
lineTable seriesList cats dateList format unitText localeValue isStacked name =
    let
        base =
            configure []

        config =
            { base
                | categories = cats
                , dates = dateList
                , valueFormat = format
                , unit = unitText
                , locale = localeValue
                , area = isStacked
                , stacked = isStacked
                , ariaLabel = Just name
            }
    in
    lineTableOf config (prepare config seriesList)


{-| The hidden data table of a line chart with `times`, drawn through `Html.Lazy` like
`lineTable`: the moments and the settings (their zone) take the place of the categories
and the dates.
-}
lineTimeTable : List Series -> List Time.Posix -> Settings -> Maybe (Float -> String) -> String -> Locale -> Bool -> String -> Html msg
lineTimeTable seriesList moments settingsValue format unitText localeValue isStacked name =
    let
        base =
            configure []

        config =
            { base
                | times = moments
                , settings = settingsValue
                , valueFormat = format
                , unit = unitText
                , locale = localeValue
                , area = isStacked
                , stacked = isStacked
                , ariaLabel = Just name
            }
    in
    lineTableOf config (prepare config seriesList)


{-| The data table of a line chart: a column per series, and the total of stacked areas.
-}
lineTableOf : Config msg -> Prepared -> Html msg
lineTableOf config prepared =
    let
        t =
            texts config.locale
    in
    if isStackedArea config then
        dataTable config
            (t.category :: List.map .name prepared.series ++ [ t.total ])
            (barTableRows config prepared)

    else
        dataTable config
            (t.category :: List.map .name prepared.series)
            (tableRows config prepared)


{-| The areas are stacked with `stacked` and `area` together; `stacked` alone leaves the
lines as they are.
-}
isStackedArea : Config msg -> Bool
isStackedArea config =
    config.stacked && config.area


{-| Each series with the sum of itself and the series before it. A missing value counts as
0, but a category where no series has a value stays a gap.
-}
stackSeries : Prepared -> Prepared
stackSeries prepared =
    let
        indexes =
            List.range 0 (prepared.n - 1)

        start =
            List.map
                (\i ->
                    if List.any (\s -> valueAt i s /= Nothing) prepared.series then
                        Just 0

                    else
                        Nothing
                )
                indexes

        add s ( below, done ) =
            let
                sums =
                    List.map2 (\i sum -> Maybe.map ((+) (Maybe.withDefault 0 (valueAt i s))) sum) indexes below
            in
            ( sums, { s | values = Array.fromList sums } :: done )
    in
    { prepared | series = List.foldl add ( start, [] ) prepared.series |> Tuple.second |> List.reverse }


{-| The categories a bucketed line's slots stand for, one per bucket, in axis order.
The value that picks a bucket's point is the first series' value there (the first
series with a value, when it has none).
-}
bucketSlots : Prepared -> Maybe Placement -> List Int
bucketSlots prepared placed =
    let
        order =
            case placed of
                Just p ->
                    p.order

                Nothing ->
                    List.range 0 (prepared.n - 1)
    in
    Buckets.representatives
        (\i -> firstJust (List.map (valueAt i) prepared.series))
        (Buckets.chunks order)


{-| The tooltip of a category of a line chart: `slotTip` with a line for each
annotation nearest to it among the slots (`bucketSlotIndexes`, or every category).
-}
lineTip : Config msg -> Prepared -> Maybe Placement -> Maybe (List Int) -> Int -> String
lineTip config prepared placed bucketSlotIndexes =
    let
        base =
            if isStackedArea config then
                barTip config prepared

            else
                slotTip config prepared
    in
    if List.isEmpty config.annotations then
        base

    else
        let
            notes =
                Annotations.notes config
                    prepared
                    placed
                    (Maybe.withDefault (List.range 0 (prepared.n - 1)) bucketSlotIndexes)
        in
        \i -> Annotations.withNotes notes i (base i)


{-| The plot of a line chart. `bucketSlots` is `Just` the slots' categories when the
line is bucketed: the lines are then drawn from min-max buckets and there is one slot
per bucket, placed at the category it stands for. `drawn` has the values the lines are drawn
at (`stackSeries`, or `prepared` itself).
-}
linePlotWith : Maybe (List Int) -> Config msg -> Keys -> Axis -> Prepared -> Prepared -> Maybe Placement -> Bool -> Html msg
linePlotWith bucketSlotIndexes config keys axis prepared drawn placed showPoints =
    let
        n =
            prepared.n

        placeOf i =
            case placed of
                Just p ->
                    Array.get i p.places |> Maybe.withDefault i

                Nothing ->
                    i

        thinned run =
            case bucketSlotIndexes of
                Just _ ->
                    Buckets.thin (\i -> Buckets.bucketOf n (placeOf i)) run

                Nothing ->
                    run

        xAt i =
            case placed of
                Just p ->
                    xAtIndex p i

                Nothing ->
                    (toFloat i + 0.5) / toFloat n * 100

        yAt v =
            yPos axis v

        tipOf =
            lineTip config prepared placed bucketSlotIndexes

        baselineY =
            clamp 0 100 (yPos axis 0)

        pointsOf run =
            run
                |> List.map (\( i, v ) -> num (xAt i) ++ "," ++ num (yAt v))
                |> String.join " "

        seriesLayers ( below, s ) =
            let
                stretchesOf values =
                    (case placed of
                        Just p ->
                            timeRuns p values

                        Nothing ->
                            runs n values
                    )
                        |> List.filter (\run -> List.length run >= 2)
                        |> List.map thinned

                stretches =
                    stretchesOf s.values

                lineShapes =
                    List.map (\run -> polylineShape 2 s.dashed (pointsOf run)) stretches

                -- a hole in the dates is bridged by a dashed line
                bridgeShapes =
                    case placed of
                        Just p ->
                            List.map (\run -> polylineShape 2 True (pointsOf run)) (timeBridges p s.values)

                        Nothing ->
                            []

                areaShapes =
                    case below of
                        Just lower ->
                            -- a band down to the line of the series below; the gaps of
                            -- stacked series are the same, so the stretches match
                            List.map2 (\top bottom -> polygonShape (pointsOf (top ++ List.reverse bottom)))
                                stretches
                                (stretchesOf lower.values)

                        Nothing ->
                            baselineAreas

                baselineAreas =
                    if config.area then
                        stretches
                            |> List.filterMap
                                (\run ->
                                    case ( List.head run, List.head (List.reverse run) ) of
                                        ( Just ( first, _ ), Just ( last, _ ) ) ->
                                            Just
                                                (polygonShape
                                                    (pointsOf run
                                                        ++ " "
                                                        ++ num (xAt last)
                                                        ++ ","
                                                        ++ num baselineY
                                                        ++ " "
                                                        ++ num (xAt first)
                                                        ++ ","
                                                        ++ num baselineY
                                                    )
                                                )

                                        _ ->
                                            Nothing
                                )

                    else
                        []
            in
            (if List.isEmpty areaShapes then
                []

             else
                [ maskLayer
                    [ "klar-chart__area"
                    , if isStackedArea config then
                        "klar-chart__area--stacked"

                      else
                        ""
                    , s.cls
                    ]
                    (maskUrl 0 (String.concat areaShapes))
                ]
            )
                ++ (if List.isEmpty lineShapes then
                        []

                    else
                        [ maskLayer [ "klar-chart__line", s.cls ] (maskUrl 0 (String.concat lineShapes)) ]
                   )
                ++ (if List.isEmpty bridgeShapes then
                        []

                    else
                        [ maskLayer [ "klar-chart__line", "klar-chart__line--gap", s.cls ] (maskUrl 0 (String.concat bridgeShapes)) ]
                   )

        -- the series each one is stacked on, Nothing for the first and without stacking
        belows =
            if isStackedArea config then
                Nothing :: List.map Just drawn.series

            else
                List.map (\_ -> Nothing) drawn.series

        order =
            case placed of
                Just p ->
                    p.order

                Nothing ->
                    List.range 0 (n - 1)

        -- The last measured point of each series (rightmost in place order) always
        -- shows its marker, even when the others wait for hover (many categories,
        -- `pointsOnHover`, a dashed series): every line then carries its shape, the
        -- second cue beside its color, and matches its legend swatch.
        ends =
            List.map (\s -> lastMeasured order s) prepared.series

        -- the slots: every category, or one per bucket (its place is the bucket's)
        slotCount =
            case bucketSlotIndexes of
                Just indexes ->
                    List.length indexes

                Nothing ->
                    n

        slotList =
            case bucketSlotIndexes of
                Just indexes ->
                    List.indexedMap Tuple.pair indexes

                Nothing ->
                    List.map (\i -> ( placeOf i, i )) order

        slot ( place, i ) =
            categoryElementAt config
                keys
                slotCount
                place
                i
                (tipOf i)
                (case ( bucketSlotIndexes, placed ) of
                    ( Just _, _ ) ->
                        [ slotAt (xAt i) (100 / toFloat (max 1 slotCount)) ]

                    ( Nothing, Just p ) ->
                        [ slotSpanAt (spanAtIndex p i) (xAtIndex p i) ]

                    ( Nothing, Nothing ) ->
                        []
                )
                (List.map3 (\own s end -> ( own, s, end )) prepared.series drawn.series ends
                    |> List.filterMap
                        (\( own, s, end ) ->
                            (if valueAt i own == Nothing then
                                Nothing

                             else
                                valueAt i s
                            )
                                |> Maybe.map
                                    (\v ->
                                        Html.span
                                            [ Internal.cls
                                                [ "klar-chart__point"
                                                , s.cls
                                                , s.shape
                                                , if (showPoints && not s.dashed) || end == Just i then
                                                    ""

                                                  else
                                                    "klar-chart__point--quiet"
                                                ]
                                            , -- A value outside a fixed axis is pinned to the edge of the plot.
                                              Internal.styleVars [ ( "top", pct (clamp 0 100 (yAt v)) ) ]
                                            ]
                                            []
                                    )
                        )
                )
    in
    Html.div [ Internal.cls [ "klar-chart__plot" ] ]
        (List.map (\tick -> gridLine False "klar-chart__grid" (yAt tick)) axis.ticks
            ++ [ gridLine False
                    (if axis.lo > 0 || axis.hi < 0 then
                        "klar-chart__axis klar-chart__axis--floor"

                     else
                        "klar-chart__axis"
                    )
                    baselineY
               ]
            ++ List.concatMap seriesLayers (List.map2 Tuple.pair belows drawn.series)
            ++ [ Html.div
                    [ Internal.cls [ "klar-chart__slots" ]
                    , Internal.styleVars [ ( "--klar-n", String.fromInt slotCount ) ]
                    ]
                    (List.map slot slotList)
               , referenceView config (formatValue config) (heightOf config 220) False yAt
               , Annotations.view config prepared placed
               ]
        )


{-| The index of the last category, in the order the slots are placed, where the
series has a value.
-}
lastMeasured : List Int -> PSeries -> Maybe Int
lastMeasured order s =
    List.foldl
        (\i found ->
            if valueAt i s /= Nothing then
                Just i

            else
                found
        )
        Nothing
        order
