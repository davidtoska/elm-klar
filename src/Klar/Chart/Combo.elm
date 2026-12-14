module Klar.Chart.Combo exposing (combo, comboBody)

{-| Combo chart: bars and lines over the same categories, with an optional
secondary axis on the right.

Bars sit side by side in each category slot (never stacked), lines pass through
the centre of the slots. The first axis is built from the primary series; the
second from the series that say `secondaryAxis`. If every series is secondary,
the secondary axis acts as the only (left) axis.

-}

import Array
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Chart.Annotations as Annotations
import Klar.Chart.Axis exposing (axisFor, secondaryAxisFor, verticalTicks, yPos)
import Klar.Chart.Config exposing (configure, heightOf, referenceValues, selectable, showLegend)
import Klar.Chart.Keys as Keys exposing (Keys)
import Klar.Chart.Masks exposing (maskUrl, polylineShape)
import Klar.Chart.Numbers exposing (formatTick, formatValue, num, pct)
import Klar.Chart.Preparation exposing (categoryAt, hasAnyValue, labelledIndexes, prepare, runs, shortAt, trendOf, valueAt)
import Klar.Chart.Shared exposing (categoryElement, dataTable, describedByTrend, gridLine, header, maskLayer, referenceLegend, referenceTrend, referenceView, shell, trendNote, withState, xLabel, yLabel)
import Klar.Chart.Texts exposing (summaryLine, texts)
import Klar.Chart.Types exposing (Attribute, Axis, Config, PSeries, Prepared, Series(..), SeriesKind(..))
import Klar.Internal as Internal


{-| How a series is drawn and against which axis, as the application said it.
-}
type alias Role =
    { bars : Bool
    , secondary : Bool
    }


{-| A series with everything the drawing needs: `onRight` when it is read against
the right-hand axis, `lane` its place among the bar series.
-}
type alias Entry =
    { role : Role
    , series : PSeries
    , onRight : Bool
    , lane : Int
    }


combo : List (Attribute msg) -> List Series -> Html msg
combo attributes seriesList =
    let
        config =
            configure attributes

        prepared =
            prepare config seriesList
    in
    withState config
        "combo"
        (heightOf config 220)
        (prepared.n > 0 && hasAnyValue prepared)
        (\() -> comboBody config (List.map roleOf seriesList) prepared)


roleOf : Series -> Role
roleOf (Series s) =
    { bars = s.kind == AsBars, secondary = s.secondary }


comboBody : Config msg -> List Role -> Prepared -> Html msg
comboBody config roles prepared =
    let
        t =
            texts config.locale

        n =
            prepared.n

        heightPx =
            heightOf config 220

        allSecondary =
            not (List.isEmpty roles) && List.all .secondary roles

        entries : List Entry
        entries =
            List.map2 Tuple.pair roles prepared.series
                |> List.foldl
                    (\( role, series ) ( done, lanes ) ->
                        ( { role = role
                          , series = series
                          , onRight = role.secondary && not allSecondary
                          , lane = lanes
                          }
                            :: done
                        , if role.bars then
                            lanes + 1

                          else
                            lanes
                        )
                    )
                    ( [], 0 )
                |> Tuple.first
                |> List.reverse

        leftEntries =
            List.filter (\e -> not e.onRight) entries

        rightEntries =
            List.filter .onRight entries

        valuesOf list =
            list |> List.concatMap (\e -> Array.toList e.series.values |> List.filterMap identity)

        anyBars list =
            List.any (\e -> e.role.bars) list

        wanted =
            verticalTicks heightPx

        leftAxis =
            if allSecondary then
                secondaryAxisFor config wanted (anyBars leftEntries) (valuesOf leftEntries ++ referenceValues config)

            else
                axisFor wanted (config.includeZero || anyBars leftEntries) config.yMin config.yMax (valuesOf leftEntries ++ referenceValues config)

        rightAxis =
            if List.isEmpty rightEntries then
                Nothing

            else
                Just (secondaryAxisFor config wanted (anyBars rightEntries) (valuesOf rightEntries))

        axisOf e =
            if e.onRight then
                Maybe.withDefault leftAxis rightAxis

            else
                leftAxis

        -- The secondary axis in words: its own format, or the plain one and the unit.
        secondaryUnitSuffix =
            if config.secondaryUnit == "" then
                ""

            else
                "\u{00A0}" ++ config.secondaryUnit

        secondaryTick axis tick =
            case config.secondaryValueFormat of
                Just format ->
                    format tick

                Nothing ->
                    formatTick { config | valueFormat = Nothing } axis tick ++ secondaryUnitSuffix

        valueText secondary v =
            if secondary then
                case config.secondaryValueFormat of
                    Just format ->
                        format v

                    Nothing ->
                        formatValue { config | valueFormat = Nothing, unit = config.secondaryUnit } v

            else
                formatValue config v

        leftTick tick =
            if allSecondary then
                secondaryTick leftAxis tick

            else
                formatTick config leftAxis tick

        gutterOf labels =
            labels
                |> List.map String.length
                |> List.maximum
                |> Maybe.withDefault 3
                |> (\chars -> chars * 7 + 8)
                |> clamp 28 180

        leftLabels =
            List.map (\tick -> yLabel (yPos leftAxis tick) (leftTick tick)) leftAxis.ticks

        rightLabels =
            case rightAxis of
                Just axis ->
                    List.map (\tick -> yLabel (yPos axis tick) (secondaryTick axis tick)) axis.ticks

                Nothing ->
                    []

        every =
            max 1 (ceiling (toFloat n / toFloat (Maybe.withDefault 12 config.maxLabels)))

        slotWidth =
            100 / toFloat n

        xLabels =
            labelledIndexes n every
                |> List.map
                    (\i ->
                        xLabel ((toFloat i + 0.5) * slotWidth) (slotWidth * toFloat every) (categoryAt prepared i) (shortAt prepared i)
                    )

        tipOf i =
            entries
                |> List.filterMap
                    (\e ->
                        valueAt i e.series
                            |> Maybe.map (\v -> e.series.name ++ ": " ++ valueText e.role.secondary v)
                    )
                |> (::) (categoryAt prepared i)
                |> String.join "\n"
                |> Annotations.withNotes notes i

        notes =
            Annotations.notes config prepared Nothing (List.range 0 (n - 1))

        headers =
            t.category
                :: List.map
                    (\e ->
                        if e.role.secondary && config.secondaryUnit /= "" then
                            e.series.name ++ " (" ++ config.secondaryUnit ++ ")"

                        else
                            e.series.name
                    )
                    entries

        rows =
            List.range 0 (n - 1)
                |> List.map
                    (\i ->
                        categoryAt prepared i
                            :: List.map
                                (\e ->
                                    case valueAt i e.series of
                                        Just v ->
                                            valueText e.role.secondary v

                                        Nothing ->
                                            "-"
                                )
                                entries
                    )

        label =
            summaryLine config t.combo (List.length prepared.series) n

        keys =
            Keys.keys config "combo" n (\() -> List.map tipOf (List.range 0 (n - 1)))

        -- the reference line is read against the left-hand axis
        referenceText =
            valueText allSecondary

        plot =
            comboPlot config keys n entries leftAxis axisOf tipOf referenceText (Annotations.view config prepared Nothing)

        leftGutter =
            gutterOf (List.map (\tick -> leftTick tick) leftAxis.ticks)

        trends =
            List.filterMap (\e -> trendOf config True (valueText e.role.secondary) prepared e.series) (List.take 8 entries)
                ++ referenceTrend config referenceText
                ++ Annotations.sentences config prepared Nothing

        frame =
            case rightAxis of
                Nothing ->
                    comboFrame config keys trends heightPx leftGutter Nothing label plot leftLabels [] xLabels

                Just axis ->
                    comboFrame config
                        keys
                        trends
                        heightPx
                        leftGutter
                        (Just (gutterOf (List.map (secondaryTick axis) axis.ticks)))
                        label
                        plot
                        leftLabels
                        rightLabels
                        xLabels
    in
    shell config
        "combo"
        []
        [ header config
        , frame
        , if showLegend config (List.length entries) then
            legendOf config referenceText entries

          else
            Html.text ""
        , trendNote config keys trends
        , dataTable config headers rows
        ]


{-| The plot frame of `plotFrame` with a third column for the right-hand axis
when there is one.
-}
comboFrame : Config msg -> Keys -> List String -> Int -> Int -> Maybe Int -> String -> Html msg -> List (Html msg) -> List (Html msg) -> List (Html msg) -> Html msg
comboFrame config keys trends heightPx leftGutter rightGutter label plot leftLabels rightLabels xLabels =
    Html.div
        [ Internal.cls
            [ "klar-chart__frame"
            , if rightGutter == Nothing then
                ""

              else
                "klar-chart__frame--y2"
            ]
        , Internal.styleVars
            ([ ( "--klar-chart-h", Internal.px heightPx ), ( "--klar-chart-gutter", Internal.px leftGutter ) ]
                ++ (case rightGutter of
                        Just gutter ->
                            [ ( "--klar-chart-gutter2", Internal.px gutter ) ]

                        Nothing ->
                            []
                   )
            )
        , Attr.attribute "role"
            (if keys.on || selectable config then
                "group"

             else
                "img"
            )
        , Attr.attribute "aria-label" (Keys.frameLabel config keys label)
        , describedByTrend config keys trends
        ]
        ([ Html.div [ Internal.cls [ "klar-chart__y" ], Attr.attribute "aria-hidden" "true" ] leftLabels
         , plot
         ]
            ++ (if rightGutter == Nothing then
                    []

                else
                    [ Html.div [ Internal.cls [ "klar-chart__y2" ], Attr.attribute "aria-hidden" "true" ] rightLabels ]
               )
            ++ [ Html.div [ Internal.cls [ "klar-chart__x" ], Attr.attribute "aria-hidden" "true" ] xLabels ]
        )


{-| The legend: a bar swatch for a bar series, a line swatch for a line.
-}
legendOf : Config msg -> (Float -> String) -> List Entry -> Html msg
legendOf config referenceText entries =
    Html.ul [ Internal.cls [ "klar-chart__legend" ] ]
        (List.map
            (\e ->
                Html.li [ Internal.cls [ "klar-chart__legend-item" ] ]
                    [ Html.span
                        [ Internal.cls
                            [ "klar-chart__swatch"
                            , if e.role.bars then
                                "klar-chart__swatch--bar"

                              else
                                "klar-chart__swatch--line"
                            , e.series.cls
                            , if e.role.bars then
                                ""

                              else
                                e.series.shape
                            , if e.series.dashed && not e.role.bars then
                                "klar-chart__swatch--dashed"

                              else
                                ""
                            ]
                        , Attr.attribute "aria-hidden" "true"
                        ]
                        []
                    , Html.span [ Internal.cls [ "klar-chart__legend-label" ], Attr.title e.series.name ] [ Html.text e.series.name ]
                    ]
            )
            entries
            ++ List.map
                (\item ->
                    Html.li [ Internal.cls [ "klar-chart__legend-item" ] ]
                        [ Html.span
                            [ Internal.cls [ "klar-chart__swatch", "klar-chart__swatch--line", item.cls ]
                            , Attr.attribute "aria-hidden" "true"
                            ]
                            []
                        , Html.span [ Internal.cls [ "klar-chart__legend-label" ], Attr.title item.label ] [ Html.text item.label ]
                        ]
                )
                (referenceLegend config referenceText)
        )


comboPlot : Config msg -> Keys -> Int -> List Entry -> Axis -> (Entry -> Axis) -> (Int -> String) -> (Float -> String) -> Html msg -> Html msg
comboPlot config keys n entries leftAxis axisOf tipOf referenceText annotationLayer =
    let
        barEntries =
            List.filter (\e -> e.role.bars) entries

        lineEntries =
            List.filter (\e -> not e.role.bars) entries

        showPoints =
            not config.pointsOnHover && n <= 40

        xAt i =
            (toFloat i + 0.5) / toFloat n * 100

        -- A value outside a fixed axis is pinned to the edge of the plot.
        along e v =
            clamp 0 100 (yPos (axisOf e) v)

        lane i e =
            case valueAt i e.series of
                Just v ->
                    let
                        end =
                            along e v

                        base =
                            along e 0

                        near =
                            min end base

                        far =
                            max end base
                    in
                    Html.span [ Internal.cls [ "klar-chart__lane" ] ]
                        (if v == 0 then
                            []

                         else
                            [ Html.span
                                [ Internal.cls
                                    [ "klar-chart__bar"
                                    , e.series.cls
                                    , if v < 0 then
                                        "klar-chart__bar--down"

                                      else
                                        "klar-chart__bar--up"
                                    ]
                                , Internal.styleVars [ ( "top", pct near ), ( "bottom", pct (100 - far) ) ]
                                ]
                                []
                            ]
                        )

                Nothing ->
                    Html.span [ Internal.cls [ "klar-chart__lane" ] ] []

        point i e =
            valueAt i e.series
                |> Maybe.map
                    (\v ->
                        Html.span
                            [ Internal.cls
                                [ "klar-chart__point"
                                , e.series.cls
                                , e.series.shape
                                , if showPoints && not e.series.dashed then
                                    ""

                                  else
                                    "klar-chart__point--quiet"
                                ]
                            , Internal.styleVars [ ( "top", pct (along e v) ) ]
                            ]
                            []
                    )

        slot i =
            categoryElement config
                keys
                n
                i
                (tipOf i)
                []
                ((if List.isEmpty barEntries then
                    []

                  else
                    [ Html.span [ Internal.cls [ "klar-chart__lanes" ] ] (List.map (lane i) barEntries) ]
                 )
                    ++ List.filterMap (point i) lineEntries
                )

        lineLayer e =
            let
                pointsOf run =
                    run
                        |> List.map (\( i, v ) -> num (xAt i) ++ "," ++ num (yPos (axisOf e) v))
                        |> String.join " "

                shapes =
                    runs n e.series.values
                        |> List.filter (\run -> List.length run >= 2)
                        |> List.map (\run -> polylineShape 2 e.series.dashed (pointsOf run))
            in
            if List.isEmpty shapes then
                []

            else
                [ maskLayer [ "klar-chart__line", e.series.cls ] (maskUrl 0 (String.concat shapes)) ]
    in
    Html.div [ Internal.cls [ "klar-chart__plot" ] ]
        (List.map (\tick -> gridLine False "klar-chart__grid" (yPos leftAxis tick)) leftAxis.ticks
            ++ [ Html.div
                    [ Internal.cls
                        [ "klar-chart__slots"
                        , if List.isEmpty barEntries then
                            ""

                          else
                            "klar-chart__bars"
                        ]
                    , Internal.styleVars [ ( "--klar-n", String.fromInt n ) ]
                    ]
                    (List.map slot (List.range 0 (n - 1)))
               , gridLine False "klar-chart__axis" (clamp 0 100 (yPos leftAxis 0))
               ]
            ++ List.concatMap lineLayer lineEntries
            ++ [ referenceView config referenceText (heightOf config 220) False (yPos leftAxis), annotationLayer ]
        )
