module Klar.Chart.Bar exposing (..)

{-| Grouped/stacked horizontal and vertical bar chart rendering.
-}

import Array
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Lazy as Lazy
import Klar.Chart.Annotations as Annotations
import Klar.Chart.Axis exposing (axisFor, buildAxis, niceNum, verticalTicks, widen, xPos, yPos)
import Klar.Chart.Config exposing (area, ariaLabel, categories, centerCaption, centerLabel, configure, dates, description, emptyText, height, heightOf, hideLegend, horizontal, id, includeZero, legend, locale, maxLabels, onRetry, onSelect, pointsOnHover, range, referenceValues, selectable, settings, showLegend, stacked, thresholds, title, tone, unit, valueFormat, valueLabels, width, yMax, yMin, zoneToneFor)
import Klar.Chart.Keys as Keys exposing (Keys)
import Klar.Chart.Numbers exposing (compact, dropTrailingZeros, firstJust, formatLabel, formatTick, formatValue, isWhole, missingOr, num, pct, percentText, roundTo, sanitize, smartFormat, stepDecimals, tickGutter, trimFraction)
import Klar.Chart.Preparation exposing (Placement, barTableRows, barTip, categoryAt, hasAnyValue, horizontalHeight, labelledIndexes, piecesOf, placement, prepare, runs, seriesTrends, shortAt, slotTip, tableRows, tickRoom, valueAt, xAtIndex)
import Klar.Chart.Shared exposing (categoryElementAt, dataTable, gridLine, header, legendIfWanted, legendView, maskLayer, plotFrameWithTrend, referenceTrend, referenceView, shell, slotAt, stateOf, trendNote, withState, withStateInside, xLabel, xTick, yLabel)
import Klar.Chart.Texts exposing (summaryLine, texts)
import Klar.Chart.Types exposing (Attribute(..), Axis, Config, Data(..), LegendItem, PSeries, Piece, Prepared, Segment(..), Series(..), Slice, State(..), Texts)
import Klar.Date exposing (Date)
import Klar.Internal as Internal
import Klar.Locale exposing (Locale)
import Klar.Settings exposing (Settings)
import Time


bar : List (Attribute msg) -> List Series -> Html msg
bar attributes seriesList =
    let
        config =
            configure attributes

        prepared =
            prepare config seriesList

        fallbackHeight =
            if config.horizontal then
                horizontalHeight config prepared

            else
                220
    in
    withState config "bar" (heightOf config fallbackHeight) (prepared.n > 0 && hasAnyValue prepared) (\() -> barBody config seriesList prepared)


barBody : Config msg -> List Series -> Prepared -> Html msg
barBody config seriesList prepared =
    let
        t =
            texts config.locale

        n =
            prepared.n

        extremes =
            List.range 0 (n - 1)
                |> List.concatMap
                    (\i ->
                        let
                            pieces =
                                piecesOf config prepared i
                        in
                        List.concatMap (\p -> [ p.from, p.to ]) pieces
                    )

        axis =
            axisFor
                (if config.horizontal then
                    5

                 else
                    verticalTicks (heightOf config 220)
                )
                True
                config.yMin
                config.yMax
                (extremes ++ referenceValues config)

        slotSize =
            100 / toFloat n

        -- A horizontal chart has a row per bar: every bar is named when its row
        -- is at least 14px high. A vertical chart thins its labels to 12.
        every =
            if config.horizontal then
                max (max 1 (ceiling (14 * toFloat n / toFloat heightPx)))
                    (case config.maxLabels of
                        Just most ->
                            ceiling (toFloat n / toFloat most)

                        Nothing ->
                            1
                    )

            else
                max 1 (ceiling (toFloat n / toFloat (Maybe.withDefault 12 config.maxLabels)))

        label =
            summaryLine config t.bar (List.length prepared.series) n

        keys =
            Keys.keys config "bar" n (\() -> List.map (barTipWith config prepared placed) (List.range 0 (n - 1)))

        -- dates that are not evenly spaced sit at their true place (vertical bars only)
        placed =
            if config.horizontal then
                Nothing

            else
                placement config prepared

        categoryLabels =
            case placed of
                Just p ->
                    List.map (\tick -> xLabel tick.x (tickRoom p.ticks tick) tick.full tick.label) p.ticks

                Nothing ->
                    labelledIndexes n every
                        |> List.map
                            (\i ->
                                if config.horizontal then
                                    Html.span
                                        [ Internal.cls [ "klar-chart__ylabel" ]
                                        , Internal.styleVars [ ( "top", pct ((toFloat i + 0.5) * slotSize) ) ]
                                        , Attr.title (categoryAt prepared i)
                                        ]
                                        [ Html.text (categoryAt prepared i) ]

                                else
                                    xLabel ((toFloat i + 0.5) * slotSize) (slotSize * toFloat every) (categoryAt prepared i) (shortAt prepared i)
                            )

        tickLabels =
            List.map
                (\tick ->
                    if config.horizontal then
                        xTick (xPos axis tick) (formatTick config axis tick)

                    else
                        yLabel (yPos axis tick) (formatTick config axis tick)
                )
                axis.ticks

        longestCategory =
            List.range 0 (n - 1)
                |> List.map (\i -> String.length (categoryAt prepared i))
                |> List.maximum
                |> Maybe.withDefault 3

        gutter =
            if config.horizontal then
                clamp 48 168 (longestCategory * 7 + 10)

            else
                tickGutter config axis

        ( yLabels, xLabels ) =
            if config.horizontal then
                ( categoryLabels, tickLabels )

            else
                ( tickLabels, categoryLabels )

        heightPx =
            heightOf config
                (if config.horizontal then
                    horizontalHeight config prepared

                 else
                    220
                )

        trends =
            seriesTrends config (not (List.isEmpty config.dates && List.isEmpty config.times)) prepared
                ++ referenceTrend config (formatValue config)
                ++ Annotations.sentences config prepared placed
    in
    shell config
        "bar"
        []
        [ header config
        , plotFrameWithTrend config
            keys
            trends
            heightPx
            gutter
            label
            (barPlot config keys axis prepared placed)
            yLabels
            xLabels
        , legendIfWanted config "bar" prepared
        , trendNote config keys trends
        , if config.showTable then
            -- Visible (showTable): drawn from the whole configuration, since the
            -- lazy tables below rebuild theirs from eight pieces and stay hidden.
            barTableOf config prepared

          else if List.isEmpty config.times then
            Lazy.lazy8 barTable
                seriesList
                config.categories
                config.dates
                config.valueFormat
                config.unit
                config.locale
                config.stacked
                (Maybe.withDefault "" (firstJust [ config.ariaLabel, config.title ]))

          else
            Lazy.lazy8 barTimeTable
                seriesList
                config.times
                config.settings
                config.valueFormat
                config.unit
                config.locale
                config.stacked
                (Maybe.withDefault "" (firstJust [ config.ariaLabel, config.title ]))
        ]


{-| The hidden data table of a bar chart, drawn through `Html.Lazy` on the pieces
of the configuration the table reads (see `Klar.Chart.Line.lineTable`).
-}
barTable : List Series -> List String -> List Date -> Maybe (Float -> String) -> String -> Locale -> Bool -> String -> Html msg
barTable seriesList cats dateList format unitText localeValue isStacked name =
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
                , stacked = isStacked
                , ariaLabel = Just name
            }

        prepared =
            prepare config seriesList
    in
    barTableOf config prepared


{-| The hidden data table of a bar chart with `times`, drawn through `Html.Lazy` like
`barTable`: the moments and the settings (their zone) take the place of the categories
and the dates.
-}
barTimeTable : List Series -> List Time.Posix -> Settings -> Maybe (Float -> String) -> String -> Locale -> Bool -> String -> Html msg
barTimeTable seriesList moments settingsValue format unitText localeValue isStacked name =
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
                , stacked = isStacked
                , ariaLabel = Just name
            }
    in
    barTableOf config (prepare config seriesList)


barTableOf : Config msg -> Prepared -> Html msg
barTableOf config prepared =
    let
        isStacked =
            config.stacked

        t =
            texts config.locale
    in
    dataTable config
        (t.category
            :: List.map .name prepared.series
            ++ (if isStacked then
                    [ t.total ]

                else
                    []
               )
        )
        (barTableRows config prepared)


{-| The tooltip of a category of a bar chart: `barTip` with a line for each annotation
nearest to it.
-}
barTipWith : Config msg -> Prepared -> Maybe Placement -> Int -> String
barTipWith config prepared placed =
    if List.isEmpty config.annotations then
        barTip config prepared

    else
        let
            notes =
                Annotations.notes config prepared placed (List.range 0 (prepared.n - 1))
        in
        \i -> Annotations.withNotes notes i (barTip config prepared i)


barPlot : Config msg -> Keys -> Axis -> Prepared -> Maybe Placement -> Html msg
barPlot config keys axis prepared placed =
    let
        n =
            prepared.n

        groupCount =
            max 1 (List.length prepared.series)

        horizontalBars =
            config.horizontal

        -- A bar that is longer than a fixed axis ends at the edge of the plot.
        along v =
            clamp 0
                100
                (if horizontalBars then
                    xPos axis v

                 else
                    yPos axis v
                )

        zero =
            clamp 0 100 (along 0)

        barsInView =
            n
                * (if config.stacked then
                    1

                   else
                    groupCount
                  )

        -- Labels need room: skip them when the bars are many.
        roomForLabels =
            config.valueLabels
                && barsInView
                <= (if horizontalBars then
                        60

                    else
                        24
                   )

        drawBar piece =
            let
                a =
                    along piece.from

                b =
                    along piece.to

                near =
                    min a b

                far =
                    max a b

                negative =
                    piece.value < 0

                endClass =
                    if not piece.outer then
                        ""

                    else if horizontalBars then
                        if negative then
                            "klar-chart__bar--left"

                        else
                            "klar-chart__bar--right"

                    else if negative then
                        "klar-chart__bar--down"

                    else
                        "klar-chart__bar--up"

                stackClass =
                    if config.stacked then
                        "klar-chart__bar--stacked "
                            ++ (if negative then
                                    "klar-chart__bar--neg"

                                else
                                    "klar-chart__bar--pos"
                               )

                    else
                        ""
            in
            Html.span
                [ Internal.cls [ "klar-chart__bar", piece.series.cls, endClass, stackClass ]
                , Internal.styleVars
                    (if horizontalBars then
                        [ ( "left", pct near ), ( "right", pct (100 - far) ) ]

                     else
                        [ ( "top", pct near ), ( "bottom", pct (100 - far) ) ]
                    )
                ]
                []

        -- A zero draws nothing: no bar, only its label.
        barSpan piece =
            if piece.value == 0 then
                Html.text ""

            else
                drawBar piece

        -- A label at the end of a bar: `endValue` is where the bar ends (data
        -- units), `shown` is the number written.
        valueLabel endValue shown =
            Html.span
                [ Internal.cls
                    [ "klar-chart__value"
                    , "klar-tabular"
                    , if endValue < 0 then
                        "klar-chart__value--neg"

                      else
                        ""
                    ]
                , Internal.styleVars
                    [ ( if horizontalBars then
                            "left"

                        else
                            "top"
                      , pct (along endValue)
                      )
                    ]
                ]
                [ Html.text (formatLabel config shown) ]

        slot i =
            let
                pieces =
                    piecesOf config prepared i

                lanes =
                    if config.stacked then
                        let
                            total =
                                List.sum (List.map .value pieces)

                            top =
                                List.foldl (\p acc -> max acc (max p.from p.to)) 0 pieces

                            bottom =
                                List.foldl (\p acc -> min acc (min p.from p.to)) 0 pieces
                        in
                        [ Html.span [ Internal.cls [ "klar-chart__lane" ] ]
                            (List.map barSpan pieces
                                ++ (if roomForLabels && not (List.isEmpty pieces) then
                                        [ valueLabel
                                            (if top > 0 then
                                                top

                                             else
                                                bottom
                                            )
                                            total
                                        ]

                                    else
                                        []
                                   )
                            )
                        ]

                    else
                        List.range 0 (groupCount - 1)
                            |> List.map
                                (\index ->
                                    case List.filter (\p -> p.index == index) pieces |> List.head of
                                        Just piece ->
                                            Html.span [ Internal.cls [ "klar-chart__lane" ] ]
                                                (barSpan piece
                                                    :: (if roomForLabels then
                                                            [ valueLabel piece.to piece.value ]

                                                        else
                                                            []
                                                       )
                                                )

                                        Nothing ->
                                            Html.span [ Internal.cls [ "klar-chart__lane" ] ] []
                                )
            in
            categoryElementAt config
                keys
                prepared.n
                (case placed of
                    Just p ->
                        Array.get i p.places |> Maybe.withDefault i

                    Nothing ->
                        i
                )
                i
                (barTipWith config prepared placed i)
                (case placed of
                    Just p ->
                        [ slotAt (xAtIndex p i) p.width ]

                    Nothing ->
                        []
                )
                [ Html.span [ Internal.cls [ "klar-chart__lanes" ] ] lanes ]
    in
    Html.div
        [ Internal.cls
            [ "klar-chart__plot"
            , if horizontalBars then
                "klar-chart__plot--horizontal"

              else
                ""
            ]
        ]
        (List.map (\tick -> gridLine horizontalBars "klar-chart__grid" (along tick)) axis.ticks
            ++ [ Html.div
                    [ Internal.cls [ "klar-chart__slots", "klar-chart__bars" ]
                    , Internal.styleVars [ ( "--klar-n", String.fromInt n ) ]
                    ]
                    (List.map slot
                        (case placed of
                            Just p ->
                                p.order

                            Nothing ->
                                List.range 0 (n - 1)
                        )
                    )
               , gridLine horizontalBars "klar-chart__axis" zero
               , if horizontalBars then
                    Html.text ""

                 else
                    Annotations.view config prepared placed
               , referenceView config
                    (formatValue config)
                    (heightOf config 220)
                    horizontalBars
                    (if horizontalBars then
                        xPos axis

                     else
                        yPos axis
                    )
               ]
        )
