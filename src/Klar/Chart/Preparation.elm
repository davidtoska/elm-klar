module Klar.Chart.Preparation exposing (..)

{-| Pure series arrays, line runs, stacked bars, data-table rows and tooltip values.
-}

import Array exposing (Array)
import Klar.Chart.Colors exposing (colorClass, shapeClass, toneClass, toneClassFor)
import Klar.Chart.Data exposing (byCategory, byDate, dashed, noData, segment, segmentSlot, segmentTone, series, seriesMaybe, withSlot, withTone)
import Klar.Chart.Numbers exposing (compact, dropTrailingZeros, firstJust, formatLabel, formatTick, formatValue, isWhole, missingOr, num, pct, percentText, roundTo, sanitize, smartFormat, stepDecimals, tickGutter, trimFraction)
import Klar.Chart.Texts exposing (summaryLine, texts, trendSentence, valueIn)
import Klar.Chart.TimeAxis as TimeAxis
import Klar.Chart.Types exposing (Attribute(..), Axis, Config, Data(..), LegendItem, PSeries, Piece, Prepared, Segment(..), Series(..), Slice, State(..), Texts)
import Klar.Date as Date
import Klar.Format as Format
import Klar.Settings as Settings
import Set exposing (Set)
import Time


prepare : Config msg -> List Series -> Prepared
prepare config list =
    let
        longest =
            list
                |> List.map (\(Series s) -> List.length s.values)
                |> List.maximum
                |> Maybe.withDefault 0

        n =
            List.foldl max longest [ List.length config.categories, List.length config.dates, List.length config.times ]

        catArray =
            if not (List.isEmpty config.times) then
                Array.fromList (List.map (fullTime config) config.times)

            else if List.isEmpty config.dates then
                Array.fromList config.categories

            else
                Array.fromList (List.map (Format.date config.locale) config.dates)

        shortArray =
            if not (List.isEmpty config.times) then
                Array.fromList (shortTimes config)

            else if List.isEmpty config.dates then
                catArray

            else
                Array.fromList (List.map (Format.dateShort config.locale) config.dates)

        labelAtIn array i =
            Array.get i array |> Maybe.withDefault (String.fromInt (i + 1))

        labelAt =
            labelAtIn catArray

        build index (Series s) =
            { name = s.name
            , values = Array.fromList s.values
            , cls = colorClass config.tone index s.color s.tone
            , shape = shapeClass index s.color
            , dashed = s.dashed
            }
    in
    { n = n
    , cats = Array.fromList (List.map labelAt (List.range 0 (n - 1)))
    , short = Array.fromList (List.map (labelAtIn shortArray) (List.range 0 (n - 1)))
    , series = List.indexedMap build list
    }


{-| A moment of `times` written whole, for the tooltip, the keyboard, the trend note and
the data table: the date and the time in the language and the zone of the settings, with
" UTC" while the zone is not known (`Settings.dateTime`).
-}
fullTime : Config msg -> Time.Posix -> String
fullTime config moment =
    Settings.dateTime (Settings.withLocale config.locale config.settings) moment


{-| The moments of `times` written short, for an axis label by index (a chart
of a single moment, which has no time placement): the time (`14:05`) when every moment is on one day of the
zone, the short date and the time (`15 Dec 14:05`) when they cover several days, so no
two rows read the same.
-}
shortTimes : Config msg -> List String
shortTimes config =
    let
        zone =
            Settings.zone config.settings

        days =
            List.map (Date.fromPosix zone >> Date.toEpochDay) config.times

        oneDay =
            List.minimum days == List.maximum days
    in
    List.map
        (\moment ->
            if oneDay then
                Format.time zone moment

            else
                Format.dateShort config.locale (Date.fromPosix zone moment) ++ " " ++ Format.time zone moment
        )
        config.times


valueAt : Int -> PSeries -> Maybe Float
valueAt i s =
    Array.get i s.values |> Maybe.andThen identity


hasAnyValue : Prepared -> Bool
hasAnyValue prepared =
    prepared.series
        |> List.any (\s -> s.values |> Array.toList |> List.any (\v -> v /= Nothing))


categoryAt : Prepared -> Int -> String
categoryAt prepared i =
    Array.get i prepared.cats |> Maybe.withDefault ""


{-| The label under the axis: as short as the category can be written.
-}
shortAt : Prepared -> Int -> String
shortAt prepared i =
    Array.get i prepared.short |> Maybe.withDefault ""


{-| The categories that get a label on the axis when every `every`-th one has
room: the first, every `every`-th after it, and always the last (usually the most
recent period); the label just before the last is dropped when the two would be
closer than `every`.
-}
labelledIndexes : Int -> Int -> List Int
labelledIndexes n every =
    List.range 0 (n - 1)
        |> List.filter (\i -> i == n - 1 || (modBy every i == 0 && n - 1 - i >= every))


tableRows : Config msg -> Prepared -> List (List String)
tableRows config prepared =
    List.range 0 (prepared.n - 1)
        |> List.map
            (\i ->
                categoryAt prepared i
                    :: List.map
                        (\s ->
                            case valueAt i s of
                                Just v ->
                                    formatValue config v

                                Nothing ->
                                    "-"
                        )
                        prepared.series
            )


{-| The tooltip text of one category: its name and a line per series.
-}
slotTip : Config msg -> Prepared -> Int -> String
slotTip config prepared i =
    let
        rows =
            prepared.series
                |> List.filterMap
                    (\s ->
                        valueAt i s
                            |> Maybe.map (\v -> s.name ++ ": " ++ formatValue config v)
                    )
    in
    String.join "\n" (categoryAt prepared i :: rows)


{-| Unbroken stretches of a series: a missing value ends a run.
-}
runs : Int -> Array (Maybe Float) -> List (List ( Int, Float ))
runs n values =
    let
        step i ( current, done ) =
            case Array.get i values |> Maybe.andThen identity of
                Just v ->
                    ( ( i, v ) :: current, done )

                Nothing ->
                    if List.isEmpty current then
                        ( [], done )

                    else
                        ( [], List.reverse current :: done )

        ( rest, finished ) =
            List.foldl step ( [], [] ) (List.range 0 (n - 1))
    in
    List.reverse
        (if List.isEmpty rest then
            finished

         else
            List.reverse rest :: finished
        )


horizontalHeight : Config msg -> Prepared -> Int
horizontalHeight config prepared =
    let
        perCategory =
            if config.stacked then
                28

            else
                max 28 (List.length prepared.series * 16 + 12)
    in
    clamp 120 1200 (prepared.n * perCategory + 4)


{-| The bars of one category: for grouped bars each from 0 to its value, for
stacked bars on top of each other (positives upwards, negatives downwards).
-}
piecesOf : Config msg -> Prepared -> Int -> List Piece
piecesOf config prepared i =
    let
        present =
            prepared.series
                |> List.indexedMap Tuple.pair
                |> List.filterMap
                    (\( index, s ) ->
                        valueAt i s |> Maybe.map (\v -> { series = s, index = index, value = v, from = 0, to = v, outer = True })
                    )
    in
    if config.stacked then
        let
            stackStep piece ( posTop, negTop, done ) =
                if piece.value >= 0 then
                    ( posTop + piece.value, negTop, { piece | from = posTop, to = posTop + piece.value } :: done )

                else
                    ( posTop, negTop + piece.value, { piece | from = negTop, to = negTop + piece.value } :: done )

            ( _, _, stackedPieces ) =
                List.foldl stackStep ( 0, 0, [] ) present

            lastPositive =
                stackedPieces |> List.filter (\p -> p.value >= 0) |> List.head |> Maybe.map .index

            lastNegative =
                stackedPieces |> List.filter (\p -> p.value < 0) |> List.head |> Maybe.map .index
        in
        stackedPieces
            |> List.reverse
            |> List.map
                (\p ->
                    { p
                        | outer =
                            if p.value >= 0 then
                                Just p.index == lastPositive

                            else
                                Just p.index == lastNegative
                    }
                )

    else
        present


barTableRows : Config msg -> Prepared -> List (List String)
barTableRows config prepared =
    List.range 0 (prepared.n - 1)
        |> List.map
            (\i ->
                let
                    cells =
                        List.map
                            (\s ->
                                case valueAt i s of
                                    Just v ->
                                        formatValue config v

                                    Nothing ->
                                        "-"
                            )
                            prepared.series

                    total =
                        prepared.series |> List.filterMap (valueAt i) |> List.sum
                in
                (categoryAt prepared i :: cells)
                    ++ (if config.stacked then
                            [ formatValue config total ]

                        else
                            []
                       )
            )


barTip : Config msg -> Prepared -> Int -> String
barTip config prepared i =
    let
        base =
            slotTip config prepared i

        total =
            prepared.series |> List.filterMap (valueAt i) |> List.sum

        t =
            texts config.locale
    in
    if config.stacked && List.length prepared.series > 1 then
        base ++ "\n" ++ t.total ++ ": " ++ formatValue config total

    else
        base


{-| Where the categories of a chart with `dates` sit on the horizontal axis when the dates are
not evenly spaced. Evenly spaced dates give no placement: the chart keeps its slots by index.
A chart with `times` is always placed, in seconds, with slots as wide as its typical step.

  - `xs`: for each input index, its x position in percent of the plot width.
  - `places`: for each input index, its place in the sorted dates.
  - `order`: the input indices from the earliest date to the latest.
  - `width`: the width in percent of one smallest step: the room of a bar, which never
    overlaps its neighbours.
  - `spans`: for each input index, the left and right edge in percent of its slot on a line
    chart (the pointer's and the keyboard's target). For dates it is the slot of `width`
    around the point; for times it reaches halfway to each neighbour in time (and to the
    edge of the plot at the ends), so slots never overlap and never leave a hole.
  - `gaps`: pairs of input indices, neighbours in time, with a hole between them.
  - `ticks`: the ticks of the axis: x position, full date, short label, major.

The plot is as long as the span of the dates plus one step (the smallest for dates, the
median for times), so that a point sits half a step from the edge, exactly as a slot does
when the dates are evenly spaced.

-}
type alias Placement =
    { xs : Array Float
    , places : Array Int
    , order : List Int
    , width : Float
    , spans : Array ( Float, Float )
    , gaps : List ( Int, Int )
    , ticks : List PlacedTick
    }


type alias PlacedTick =
    { x : Float
    , full : String
    , label : String
    , major : Bool
    }


placement : Config msg -> Prepared -> Maybe Placement
placement config prepared =
    let
        wanted =
            Maybe.withDefault 12 config.maxLabels
    in
    if not (List.isEmpty config.times) then
        -- Moments are always placed (also when evenly spaced), so that the ticks fall on
        -- the clock (14:00, 14:15 ...) rather than on every few samples. The plot's margin
        -- is the typical (median) step, so samples a second or two apart do not squeeze
        -- the plot; bars are as wide as the smallest step, so they never overlap, and the
        -- slots of a line reach halfway to their neighbours.
        if List.length config.times /= prepared.n then
            Nothing

        else
            let
                layout =
                    TimeAxis.layoutOf (List.map TimeAxis.secondsOf config.times)

                steps =
                    List.map2 (-) (List.drop 1 layout.days) layout.days
                        |> List.filter (\d -> d > 0)

                typical =
                    round (TimeAxis.median steps)
            in
            if typical <= 0 then
                Nothing

            else
                Just
                    (placeOn layout
                        { margin = typical, bar = min typical (List.minimum steps |> Maybe.withDefault typical), midpoints = True }
                        (TimeAxis.timeTicks config.locale (Settings.zone config.settings) wanted config.times
                            |> List.map (\tick -> { at = tick.second, full = fullTime config tick.posix, label = tick.label, major = tick.major })
                        )
                    )

    else if List.isEmpty config.dates || List.length config.dates /= prepared.n then
        Nothing

    else
        let
            layout =
                TimeAxis.layout config.dates

            smallest =
                List.map2 (-) (List.drop 1 layout.days) layout.days
                    |> List.filter (\d -> d > 0)
                    |> List.minimum
        in
        case ( layout.even, smallest ) of
            ( False, Just step ) ->
                Just
                    (placeOn layout
                        { margin = step, bar = step, midpoints = False }
                        (TimeAxis.ticks config.locale wanted config.dates
                            |> List.map (\tick -> { at = tick.day, full = Format.date config.locale tick.date, label = tick.label, major = tick.major })
                        )
                    )

            _ ->
                Nothing


{-| The placement of a layout (epoch days or seconds), with ticks at values on the same
scale. `margin` is the step added to the span (half of it at each end), `bar` the width
of a bar, and `midpoints` says whether the slots of a line reach halfway to their
neighbours (times) or are `bar` wide around their point (dates).
-}
placeOn : TimeAxis.Layout -> { margin : Int, bar : Int, midpoints : Bool } -> List { at : Int, full : String, label : String, major : Bool } -> Placement
placeOn layout steps ticks =
    let
        days =
            layout.days

        first =
            List.head days |> Maybe.withDefault 0

        last =
            List.reverse days |> List.head |> Maybe.withDefault 0

        total =
            toFloat (last - first + steps.margin)

        xOf day =
            (toFloat (day - first) + toFloat steps.margin / 2) / total * 100

        width =
            toFloat steps.bar / total * 100

        sortedXs =
            Array.fromList (List.map xOf days)

        count =
            Array.length sortedXs

        spanAt place =
            let
                x =
                    Array.get place sortedXs |> Maybe.withDefault 50

                halfway other =
                    Array.get other sortedXs |> Maybe.map (\o -> (o + x) / 2)
            in
            if steps.midpoints then
                ( if place == 0 then
                    0

                  else
                    halfway (place - 1) |> Maybe.withDefault 0
                , if place == count - 1 then
                    100

                  else
                    halfway (place + 1) |> Maybe.withDefault 100
                )

            else
                ( x - width / 2, x + width / 2 )

        orderArray =
            Array.fromList layout.order

        inputAt place =
            Array.get place orderArray |> Maybe.withDefault 0
    in
    { xs = Array.fromList (List.map (\place -> Array.get place sortedXs |> Maybe.withDefault 50) layout.rank)
    , places = Array.fromList layout.rank
    , order = layout.order
    , width = width
    , spans = Array.fromList (List.map spanAt layout.rank)
    , gaps = List.map (\( a, b ) -> ( inputAt a, inputAt b )) layout.gaps
    , ticks =
        List.map
            (\tick ->
                { x = xOf tick.at
                , full = tick.full
                , label = tick.label
                , major = tick.major
                }
            )
            ticks
    }


xAtIndex : Placement -> Int -> Float
xAtIndex placed i =
    Array.get i placed.xs |> Maybe.withDefault 0


{-| The left and right edge (percent) of the line-chart slot of an input index.
-}
spanAtIndex : Placement -> Int -> ( Float, Float )
spanAtIndex placed i =
    Array.get i placed.spans |> Maybe.withDefault ( 0, 0 )


{-| The room each tick label may use: the distance to the nearest neighbouring tick.
-}
tickRoom : List PlacedTick -> PlacedTick -> Float
tickRoom ticks tick =
    ticks
        |> List.filter (\other -> other.x /= tick.x)
        |> List.map (\other -> abs (other.x - tick.x))
        |> List.minimum
        |> Maybe.withDefault 100


{-| Unbroken stretches of a series on a time axis: a missing value, or a hole in the dates
(`gaps`, pairs of input indices), ends a run. The points of a run are in time order.
-}
timeRuns : Placement -> Array (Maybe Float) -> List (List ( Int, Float ))
timeRuns placed values =
    let
        breaksBefore : Set Int
        breaksBefore =
            placed.gaps |> List.map Tuple.second |> Set.fromList

        close current done =
            if List.isEmpty current then
                done

            else
                List.reverse current :: done

        step i ( current, done ) =
            let
                ( open, finished ) =
                    if Set.member i breaksBefore then
                        ( [], close current done )

                    else
                        ( current, done )
            in
            case Array.get i values |> Maybe.andThen identity of
                Just v ->
                    ( ( i, v ) :: open, finished )

                Nothing ->
                    ( [], close open finished )

        ( rest, all ) =
            List.foldl step ( [], [] ) placed.order
    in
    List.reverse (close rest all)


{-| The dashed bridges over the holes of the dates: for each hole where the series has a
value on both sides, the two points.
-}
timeBridges : Placement -> Array (Maybe Float) -> List (List ( Int, Float ))
timeBridges placed values =
    placed.gaps
        |> List.filterMap
            (\( a, b ) ->
                case ( Array.get a values |> Maybe.andThen identity, Array.get b values |> Maybe.andThen identity ) of
                    ( Just va, Just vb ) ->
                        Just [ ( a, va ), ( b, vb ) ]

                    _ ->
                        Nothing
            )


{-| The trend note of a line or bar chart (see `Klar.Chart.Shared.trendNote`): a
sentence per series, for the first eight series (the data table has the rest).
`withEnds` adds where each series starts and ends, for categories read in order.
-}
seriesTrends : Config msg -> Bool -> Prepared -> List String
seriesTrends config withEnds prepared =
    List.filterMap (trendOf config withEnds (formatValue config) prepared) (List.take 8 prepared.series)


{-| The indexes of the categories in the order they are read: by time for `times` and
`dates` given in another order (equal moments keep the order given), and as given for
`categories`.
-}
timeOrder : Config msg -> Prepared -> List Int
timeOrder config prepared =
    let
        indexes =
            List.range 0 (prepared.n - 1)
    in
    if not (List.isEmpty config.times) && List.length config.times == prepared.n then
        List.map2 Tuple.pair (List.map Time.posixToMillis config.times) indexes
            |> List.sortBy Tuple.first
            |> List.map Tuple.second

    else if not (List.isEmpty config.dates) && List.length config.dates == prepared.n then
        List.map2 Tuple.pair (List.map Date.toEpochDay config.dates) indexes
            |> List.sortBy Tuple.first
            |> List.map Tuple.second

    else
        indexes


{-| The trend note's sentence for one series: its lowest and its highest value with
their categories, and with `withEnds` its first and its last value, in time order (see
`timeOrder`). The first of equal values wins. Nothing for a series with no values.
-}
trendOf : Config msg -> Bool -> (Float -> String) -> Prepared -> PSeries -> Maybe String
trendOf config withEnds format prepared s =
    let
        known =
            timeOrder config prepared
                |> List.filterMap (\i -> Maybe.map (\v -> ( i, v )) (valueAt i s))

        extreme better =
            List.foldl
                (\( i, v ) found ->
                    case found of
                        Just ( _, best ) ->
                            if better v best then
                                Just ( i, v )

                            else
                                found

                        Nothing ->
                            Just ( i, v )
                )
                Nothing
                known

        written ( i, v ) =
            valueIn (format v) (categoryAt prepared i)
    in
    case ( ( List.head known, List.head (List.reverse known) ), ( extreme (<), extreme (>) ) ) of
        ( ( Just first, Just last ), ( Just low, Just high ) ) ->
            Just
                (trendSentence config.locale
                    { name = s.name
                    , ends =
                        if withEnds then
                            Just { first = written first, last = written last }

                        else
                            Nothing
                    , low = written low
                    , high = written high
                    , single = List.length known == 1
                    }
                )

        _ ->
            Nothing
