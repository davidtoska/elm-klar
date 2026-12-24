module Klar.Chart.Bar exposing (..)

{-| Grouped/stacked horizontal and vertical bar chart rendering.
-}

import Array
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Lazy as Lazy
import Klar.Chart.Annotations as Annotations
import Klar.Chart.Axis exposing (axisWithReference, verticalTicks, xPos, yPos)
import Klar.Chart.Config exposing (area, ariaLabel, categories, centerCaption, centerLabel, configure, dates, description, emptyText, height, heightOf, hideLegend, horizontal, id, includeZero, legend, locale, maxLabels, onRetry, onSelect, pointsOnHover, range, referenceValues, selectable, settings, showLegend, stacked, thresholds, title, tone, unit, valueFormat, valueLabels, width, yMax, yMin, zoneToneFor)
import Klar.Chart.Keys as Keys exposing (Keys)
import Klar.Chart.Labels as Labels
import Klar.Chart.Numbers exposing (compact, dropTrailingZeros, firstJust, formatLabel, formatTick, formatValue, isWhole, missingOr, num, pct, percentText, roundTo, sanitize, smartFormat, stepDecimals, tickGutter, trimFraction)
import Klar.Chart.Preparation exposing (Placement, barTableRows, barTip, categoryAt, hasAnyValue, horizontalHeight, labelledIndexes, piecesOf, placement, prepare, runs, seriesTrends, shortAt, slotTip, tableRows, valueAt, xAtIndex)
import Klar.Chart.Shared exposing (categoryAxis, categoryElementAt, dataTable, defaultEnd, gridLine, header, legendIfWanted, legendView, maskLayer, plotFrameWithTrend, referenceTrend, referenceView, shell, slotAt, stateOf, timeAxis, trendNote, valueAxis, withState, withStateInside, yLabel)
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
            axisWithReference
                (if config.horizontal then
                    5

                 else
                    verticalTicks (heightOf config 220)
                )
                True
                config.yMin
                config.yMax
                (referenceValues config)
                extremes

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
                    timeAxis p.ticks

                Nothing ->
                    if config.horizontal then
                        labelledIndexes n every
                            |> List.map
                                (\i ->
                                    Html.span
                                        [ Internal.cls [ "klar-chart__ylabel" ]
                                        , Internal.styleVars [ ( "top", pct ((toFloat i + 0.5) * slotSize) ) ]
                                        , Attr.title (categoryAt prepared i)
                                        ]
                                        [ Html.text (categoryAt prepared i) ]
                                )

                    else
                        categoryAxis n every (categoryAt prepared) (shortAt prepared)

        tickLabels =
            if config.horizontal then
                valueAxis endPx (xPos axis) (formatTick config axis) axis.ticks

            else
                List.map (\tick -> yLabel (yPos axis tick) (formatTick config axis tick)) axis.ticks

        -- A horizontal chart keeps room at the right for its last tick and for the value
        -- written after its longest bar (`widestValue` with its distance to the bar).
        endPx =
            if config.horizontal then
                max
                    (Labels.endRoom (List.map (formatTick config axis) axis.ticks))
                    (if labelsShown config prepared then
                        ceiling (min widestValue (longestValueLabel config prepared)) + 8

                     else
                        18
                    )

            else
                defaultEnd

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
            endPx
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


{-| Whether the bars have value labels: `valueLabels`, and few enough bars.
-}
labelsShown : Config msg -> Prepared -> Bool
labelsShown config prepared =
    let
        bars =
            if config.stacked then
                prepared.n

            else
                prepared.n * max 1 (List.length prepared.series)
    in
    config.valueLabels
        && bars
        <= (if config.horizontal then
                60

            else
                24
           )


{-| The widest a bar gets to make room for its value label.
-}
widestLane : Float
widestLane =
    72


{-| The widest (px) a value label of a horizontal chart is drawn; a longer one ends in an
ellipsis. Keep in step with `.klar-chart__plot--horizontal .klar-chart__value` in
`css/Display.css`.
-}
widestValue : Float
widestValue =
    200


{-| The estimated width (px) of the longest value label: the values, or the totals of
stacked bars.
-}
longestValueLabel : Config msg -> Prepared -> Float
longestValueLabel config prepared =
    let
        shown i =
            let
                values =
                    List.filterMap (valueAt i) prepared.series
            in
            if config.stacked then
                [ List.sum values ]

            else
                values
    in
    List.range 0 (prepared.n - 1)
        |> List.concatMap shown
        |> List.map (\v -> Labels.textWidth (formatLabel config v))
        |> List.maximum
        |> Maybe.withDefault 0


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

        lanesPerSlot =
            if config.stacked then
                1

            else
                groupCount

        -- the width a value label needs, with its distance to the next one
        labelPx =
            longestValueLabel config prepared + 4

        -- Side by side bars grow to the width of their labels (24px without), up to
        -- `widestLane`; longer labels would always run into each other.
        roomForLabels =
            labelsShown config prepared && (horizontalBars || lanesPerSlot == 1 || labelPx <= widestLane)

        lanePx =
            if lanesPerSlot == 1 then
                24

            else
                clamp 24 widestLane labelPx

        -- The label of an upright bar shows while the slot is wide enough: the stylesheet
        -- compares this with the width of the lanes, which are 72% of the slot. A single
        -- label may use the whole slot, labels side by side only their own lanes.
        labelRoom =
            if lanesPerSlot == 1 then
                0.72 * labelPx

            else
                toFloat lanesPerSlot * (lanePx + 2)

        measured =
            roomForLabels && not horizontalBars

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

        -- A label at the end of a bar: `barEnd` is where the bar ends (data
        -- units), `shown` is the number written. In a horizontal chart the label of a
        -- negative bar stands on the free side of the zero line, right of it: past the
        -- end of the bar it would run into the category names. So every label starts
        -- inside the plot and goes right, where the frame keeps room (`endPx`).
        valueLabel barEnd shown =
            let
                endValue =
                    if horizontalBars then
                        max 0 barEnd

                    else
                        barEnd
            in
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
                [ Html.span
                    [ Internal.cls
                        [ "klar-chart__lanes"
                        , if measured then
                            "klar-chart__lanes--measured"

                          else
                            ""
                        ]
                    ]
                    lanes
                ]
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
                    , Internal.styleVars
                        (( "--klar-n", String.fromInt n )
                            :: (if measured then
                                    [ ( "--klar-lane", Internal.px (ceiling lanePx) ), ( "--klar-label-room", Internal.px (ceiling labelRoom) ) ]

                                else
                                    []
                               )
                        )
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
