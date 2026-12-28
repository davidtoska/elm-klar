module Klar.Chart.Scatter exposing (diameter, scatter, scatterBody)

{-| Scatter and bubble chart: points on two numeric axes.

Both axes come from `Axis.axisFor` over the drawable points. A point is an
absolutely positioned span (a button with `onSelect`) at its x and y in percent.
Without sizes every point is an 8 pixel dot; with sizes the diameter follows the
square root of the size, from 6 to 28 pixels. The dot itself is an unclipped box (its
`::after` is the tooltip, its outline the focus ring); its `::before` paints the
series' marker shape (`Colors.shapeClass`), the same shape as its legend swatch.

-}

import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar.Chart.Axis exposing (axisFor, axisWithReference, verticalTicks, xPos, yPos)
import Klar.Chart.Colors exposing (colorClass, shapeClass)
import Klar.Chart.Config exposing (configure, heightOf, referenceValues, showLegend)
import Klar.Chart.Data exposing (drawablePoints)
import Klar.Chart.Keys as Keys
import Klar.Chart.Labels as Labels
import Klar.Chart.Masks exposing (maskUrl, polylineShape)
import Klar.Chart.Numbers exposing (formatTick, formatValue, num, pct, smartFormat, tickGutter)
import Klar.Chart.Shared exposing (dataTable, gridLine, header, legendView, maskLayer, plotFrameWithTrend, referenceLegend, referenceTrend, referenceView, shell, trendNote, valueAxis, withState, yLabel)
import Klar.Chart.Texts exposing (correlation, joinedSentence, orderTip, relationSentence, summaryLine, texts, trendSentence)
import Klar.Chart.Types exposing (Attribute, Config, Point(..), PointSeries(..))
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


{-| The diameter in pixels of a bubble of `size` when the largest one is `largest`:
the area follows the size, so the diameter follows its square root. The largest
bubble is 28 pixels across and none is smaller than 6.
-}
diameter : Float -> Float -> Float
diameter largest size =
    if largest <= 0 then
        28

    else
        clamp 6 28 (28 * sqrt (size / largest))


scatterBody : Config msg -> List PointSeries -> Html msg
scatterBody config seriesList =
    let
        t =
            texts config.locale

        drawn =
            drawablePoints seriesList

        xs =
            List.map (\n -> pointOf n.point |> .x) drawn

        ys =
            List.map (\n -> pointOf n.point |> .y) drawn

        height =
            heightOf config 260

        xAxis =
            axisFor 5 False config.xMin config.xMax xs

        yAxis =
            axisWithReference (verticalTicks height) config.includeZero config.yMin config.yMax (referenceValues config) ys

        xConfig =
            { config | valueFormat = config.xValueFormat }

        formatX v =
            case config.xValueFormat of
                Just format ->
                    format v

                Nothing ->
                    smartFormat config.locale v

        xName =
            Maybe.withDefault t.x config.xAxisLabel

        yName =
            Maybe.withDefault t.y config.yAxisLabel

        sizeName =
            case config.sizeLabel of
                Just text ->
                    t.size ++ " (" ++ text ++ ")"

                Nothing ->
                    t.size

        largest =
            drawn
                |> List.filterMap (\n -> pointOf n.point |> .size)
                |> List.maximum
                |> Maybe.withDefault 0

        classOf seriesIndex =
            case List.drop seriesIndex seriesList |> List.head of
                Just (PointSeries s) ->
                    colorClass config.tone seriesIndex s.color s.tone

                Nothing ->
                    colorClass config.tone seriesIndex Nothing Nothing

        -- the marker shape of the series: the second cue beside its color
        shapeOf seriesIndex =
            case List.drop seriesIndex seriesList |> List.head of
                Just (PointSeries s) ->
                    shapeClass seriesIndex s.color

                Nothing ->
                    shapeClass seriesIndex Nothing

        seriesAt seriesIndex =
            List.drop seriesIndex seriesList |> List.head |> Maybe.map (\(PointSeries s) -> s)

        isJoined seriesIndex =
            seriesAt seriesIndex |> Maybe.map .joined |> Maybe.withDefault False

        isLabelled seriesIndex =
            seriesAt seriesIndex |> Maybe.map .labelled |> Maybe.withDefault False

        -- the drawn points of each joined series of two points or more, in the order given
        routes =
            List.range 0 (List.length seriesList - 1)
                |> List.filter isJoined
                |> List.map (\si -> ( si, List.filter (\n -> n.seriesIndex == si) drawn ))
                |> List.filter (\( _, stops ) -> List.length stops >= 2)

        -- the place of each point of a route in its order: point index -> ( place, count )
        places =
            routes
                |> List.concatMap
                    (\( _, stops ) ->
                        List.indexedMap (\k n -> ( n.index, ( k + 1, List.length stops ) )) stops
                    )
                |> Dict.fromList

        at n =
            let
                p =
                    pointOf n.point
            in
            ( clamp 0 100 (xPos xAxis p.x), clamp 0 100 (yPos yAxis p.y) )

        routeLine ( si, stops ) =
            maskLayer [ "klar-chart__line", "klar-chart__route", classOf si ]
                (maskUrl 0
                    (polylineShape 2
                        False
                        (stops
                            |> List.map (\n -> at n |> (\( x, y ) -> num x ++ "," ++ num y))
                            |> String.join " "
                        )
                    )
                )

        -- a point named in words: its label, or its x and y
        nameOf n =
            let
                p =
                    pointOf n.point
            in
            case p.label of
                Just text ->
                    text

                Nothing ->
                    "(" ++ formatX p.x ++ ", " ++ formatValue config p.y ++ ")"

        routeSentence ( si, stops ) =
            case ( List.head stops, List.head (List.reverse stops) ) of
                ( Just first, Just last ) ->
                    Just (joinedSentence config.locale first.seriesName (List.length stops) (nameOf first) (nameOf last))

                _ ->
                    Nothing

        -- a label written once more at the same place (a route that ends where it
        -- starts) is left out: it would only cover itself
        writtenLabels =
            drawn
                |> List.foldl
                    (\n ( seen, acc ) ->
                        case ( isLabelled n.seriesIndex, (pointOf n.point).label ) of
                            ( True, Just text ) ->
                                let
                                    key =
                                        ( text, at n )
                                in
                                if List.member key seen then
                                    ( seen, acc )

                                else
                                    ( key :: seen, n :: acc )

                            _ ->
                                ( seen, acc )
                    )
                    ( [], [] )
                |> Tuple.second
                |> List.reverse

        pointLabelOf n =
            let
                p =
                    pointOf n.point

                ( left, top ) =
                    at n
            in
            case ( isLabelled n.seriesIndex, p.label ) of
                ( True, Just text ) ->
                    Html.span
                        [ Internal.cls
                            [ "klar-chart__point-label"
                            , if left > 75 then
                                "klar-chart__point-label--end"

                              else
                                ""
                            ]
                        , Internal.styleVars [ ( "left", pct left ), ( "top", pct top ) ]
                        , Attr.attribute "aria-hidden" "true"
                        ]
                        [ Html.text text ]

                _ ->
                    Html.text ""

        -- the arrow keys walk the points in the order they are given, series by series
        keys =
            Keys.keys config "scatter" (List.length drawn) (\() -> List.map tipOf drawn)

        tipOf n =
            let
                p =
                    pointOf n.point
            in
            String.join "\n"
                (List.filterMap identity
                    [ Just n.seriesName
                    , p.label
                    , Just (xName ++ ": " ++ formatX p.x)
                    , Just (yName ++ ": " ++ formatValue config p.y)
                    , p.size |> Maybe.map (\s -> sizeName ++ ": " ++ smartFormat config.locale s)
                    , Dict.get n.index places |> Maybe.map (\( place, count ) -> orderTip config.locale place count)
                    ]
                )

        dot n =
            let
                p =
                    pointOf n.point

                left =
                    clamp 0 100 (xPos xAxis p.x)

                top =
                    clamp 0 100 (yPos yAxis p.y)

                tip =
                    tipOf n

                shared =
                    [ Internal.styleVars
                        ([ ( "left", pct left ), ( "top", pct top ) ]
                            ++ (case p.size of
                                    Just s ->
                                        [ ( "--klar-dot", num (diameter largest s) ++ "px" ) ]

                                    Nothing ->
                                        []
                               )
                        )
                    ]

                align =
                    if left < 33 then
                        "klar-chart__dot--tip-start"

                    else if left > 67 then
                        "klar-chart__dot--tip-end"

                    else
                        ""
            in
            Keys.keyed keys tip (Maybe.map (\toMsg -> toMsg n.index) config.onSelect) <|
                case config.onSelect of
                    Just toMsg ->
                        Html.button
                            ([ Attr.type_ "button"
                             , Internal.cls
                                [ "klar-chart__dot"
                                , "klar-chart__dot--button"
                                , classOf n.seriesIndex
                                , shapeOf n.seriesIndex
                                , align
                                ]
                             , Events.onClick (toMsg n.index)
                             , Attr.attribute "aria-label" (String.join ". " (String.lines tip))
                             , Attr.attribute "data-tip" tip
                             ]
                                ++ Keys.slotAttributes keys
                                ++ shared
                            )
                            []

                    Nothing ->
                        if keys.on then
                            Html.span
                                ([ Internal.cls [ "klar-chart__dot", classOf n.seriesIndex, shapeOf n.seriesIndex, align ]
                                 , Attr.title tip
                                 , Attr.attribute "data-keytip" tip
                                 , Attr.attribute "aria-hidden" "true"
                                 ]
                                    ++ shared
                                )
                                []

                        else
                            Html.span
                                ([ Internal.cls [ "klar-chart__dot", classOf n.seriesIndex, shapeOf n.seriesIndex ]
                                 , Attr.title tip
                                 ]
                                    ++ shared
                                )
                                []

        plot =
            Html.div [ Internal.cls [ "klar-chart__plot" ] ]
                (List.map (\tick -> gridLine False "klar-chart__grid" (yPos yAxis tick)) yAxis.ticks
                    ++ List.map (\tick -> gridLine True "klar-chart__grid" (xPos xAxis tick)) xAxis.ticks
                    ++ List.map routeLine routes
                    ++ List.map dot drawn
                    ++ List.map pointLabelOf writtenLabels
                    ++ [ referenceView config (formatValue config) height False (yPos yAxis) ]
                )

        yLabels =
            List.map (\tick -> yLabel (yPos yAxis tick) (formatTick config yAxis tick)) yAxis.ticks

        xLabels =
            valueAxis endPx (xPos xAxis) (formatTick xConfig xAxis) xAxis.ticks

        endPx =
            Labels.endRoom (List.map (formatTick xConfig xAxis) xAxis.ticks)

        axisTitle modifier text =
            case text of
                Just title ->
                    Html.div
                        [ Internal.cls [ "klar-chart__axis-title", "klar-chart__axis-title--" ++ modifier ]
                        , Attr.attribute "aria-hidden" "true"
                        ]
                        [ Html.text title ]

                Nothing ->
                    Html.text ""

        legend =
            if showLegend config (List.length seriesList) then
                legendView config.id
                    "dot"
                    (seriesList
                        |> List.indexedMap
                            (\i (PointSeries s) ->
                                { label = s.name, cls = classOf i, shape = shapeOf i, detail = "", dashed = False, select = Nothing }
                            )
                        |> (\items -> items ++ referenceLegend config (formatValue config))
                    )

            else
                Html.text ""

        -- the range of each axis in words: "X: low 1, high 9. Y: low 2, high 8."
        rangeOf name format values =
            case ( List.minimum values, List.maximum values ) of
                ( Just low, Just high ) ->
                    Just
                        (trendSentence config.locale
                            { name = name
                            , ends = Nothing
                            , low = format low
                            , high = format high
                            , single = List.length values == 1
                            }
                        )

                _ ->
                    Nothing

        trends =
            List.filterMap identity
                [ rangeOf xName formatX xs
                , rangeOf yName (formatValue config) ys
                , Maybe.map (relationSentence config.locale) (correlation (List.map2 Tuple.pair xs ys))
                ]
                ++ List.filterMap routeSentence routes
                ++ referenceTrend config (formatValue config)

        rows =
            drawn
                |> List.map
                    (\n ->
                        let
                            p =
                                pointOf n.point
                        in
                        [ n.seriesName
                        , Maybe.withDefault "" p.label
                        , formatX p.x
                        , formatValue config p.y
                        , p.size |> Maybe.map (smartFormat config.locale) |> Maybe.withDefault "–"
                        ]
                    )
    in
    shell config
        "scatter"
        []
        [ header config
        , axisTitle "y" config.yAxisLabel
        , plotFrameWithTrend config
            keys
            trends
            endPx
            height
            (tickGutter config yAxis)
            (summaryLine config t.scatter (List.length seriesList) (pointCount seriesList))
            plot
            yLabels
            xLabels
        , axisTitle "x" config.xAxisLabel
        , legend
        , trendNote config keys trends
        , dataTable config
            [ t.series, t.label, xName, yName, sizeName ]
            rows
        ]


pointOf : Point -> { x : Float, y : Float, size : Maybe Float, label : Maybe String }
pointOf (Point p) =
    p
