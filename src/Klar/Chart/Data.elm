module Klar.Chart.Data exposing (..)

{-| Series, segments and coordinated category/date data constructors.
-}

import Klar.Chart.Numbers exposing (compact, dropTrailingZeros, firstJust, formatLabel, formatTick, formatValue, isWhole, missingOr, num, pct, percentText, roundTo, sanitize, smartFormat, stepDecimals, tickGutter, trimFraction)
import Klar.Chart.Types exposing (Attribute(..), Axis, Config, Data(..), Grid(..), LegendItem, PSeries, Piece, Point(..), PointSeries(..), Prepared, Segment(..), Series(..), SeriesKind(..), Slice, State(..), Texts)
import Klar.Date exposing (Date)
import Klar.Theme as Theme exposing (Tone(..))
import Time


series : String -> List Float -> Series
series name values =
    Series { name = name, values = List.map sanitize values, color = Nothing, tone = Nothing, dashed = False, kind = AsLine, secondary = False }


seriesMaybe : String -> List (Maybe Float) -> Series
seriesMaybe name values =
    Series { name = name, values = List.map (Maybe.andThen sanitize) values, color = Nothing, tone = Nothing, dashed = False, kind = AsLine, secondary = False }


withSlot : Int -> Series -> Series
withSlot slot (Series s) =
    Series { s | color = Just slot }


withTone : Tone -> Series -> Series
withTone value (Series s) =
    Series { s | tone = Just value }


dashed : Series -> Series
dashed (Series s) =
    Series { s | dashed = True }


segment : String -> Float -> Segment
segment label value =
    Segment { label = label, value = Maybe.withDefault 0 (sanitize value) |> max 0, color = Nothing, tone = Nothing }


segmentSlot : Int -> Segment -> Segment
segmentSlot slot (Segment s) =
    Segment { s | color = Just slot }


segmentTone : Tone -> Segment -> Segment
segmentTone value (Segment s) =
    Segment { s | tone = Just value }


byCategory : List String -> List Series -> Data
byCategory names list =
    Data { categories = names, dates = [], times = [], series = list }


byDate : List Date -> List Series -> Data
byDate days list =
    Data { categories = [], dates = days, times = [], series = list }


byTime : List Time.Posix -> List Series -> Data
byTime moments list =
    Data { categories = [], dates = [], times = moments, series = list }


noData : Data
noData =
    Data { categories = [], dates = [], times = [], series = [] }


asBars : Series -> Series
asBars (Series s) =
    Series { s | kind = AsBars }


asLine : Series -> Series
asLine (Series s) =
    Series { s | kind = AsLine }


secondaryAxis : Series -> Series
secondaryAxis (Series s) =
    Series { s | secondary = True }


point : Float -> Float -> Point
point x y =
    Point { x = x, y = y, size = Nothing, label = Nothing }


pointSize : Float -> Point -> Point
pointSize size (Point p) =
    case sanitize size of
        Just finite ->
            if finite > 0 then
                Point { p | size = Just finite }

            else
                Point p

        Nothing ->
            Point p


pointLabel : String -> Point -> Point
pointLabel text (Point p) =
    Point { p | label = Just text }


{-| A series of points. Every point given is kept, so the index of a point (the
`onSelect` number) counts all of them; `drawablePoints` leaves out the ones whose x
or y is not a finite number.
-}
pointSeries : String -> List Point -> PointSeries
pointSeries name points =
    PointSeries
        { name = name
        , points = points
        , color = Nothing
        , tone = Nothing
        , joined = False
        , labelled = False
        }


joined : PointSeries -> PointSeries
joined (PointSeries s) =
    PointSeries { s | joined = True }


labelled : PointSeries -> PointSeries
labelled (PointSeries s) =
    PointSeries { s | labelled = True }


{-| A point that can be drawn: both x and y are finite numbers.
-}
isDrawable : Point -> Bool
isDrawable (Point p) =
    sanitize p.x /= Nothing && sanitize p.y /= Nothing


{-| Every point of every series, numbered in the order given (the first series
first), and the position of its series. The number counts all the points, also the
ones that are not drawn.
-}
numberedPoints : List PointSeries -> List { index : Int, seriesIndex : Int, seriesName : String, point : Point }
numberedPoints seriesList =
    seriesList
        |> List.indexedMap (\seriesIndex (PointSeries s) -> List.map (\p -> ( seriesIndex, s.name, p )) s.points)
        |> List.concat
        |> List.indexedMap
            (\index ( seriesIndex, seriesName, p ) ->
                { index = index, seriesIndex = seriesIndex, seriesName = seriesName, point = p }
            )


{-| The points that are drawn and listed, each with the number it had among all the
points given.
-}
drawablePoints : List PointSeries -> List { index : Int, seriesIndex : Int, seriesName : String, point : Point }
drawablePoints seriesList =
    List.filter (\n -> isDrawable n.point) (numberedPoints seriesList)


pointSlot : Int -> PointSeries -> PointSeries
pointSlot slot (PointSeries s) =
    PointSeries { s | color = Just slot }


pointTone : Tone -> PointSeries -> PointSeries
pointTone value (PointSeries s) =
    PointSeries { s | tone = Just value }


grid : { rows : List String, columns : List String, cells : List (List (Maybe Float)) } -> Grid
grid given =
    Grid { given | cells = List.map (List.map (Maybe.andThen sanitize)) given.cells }
