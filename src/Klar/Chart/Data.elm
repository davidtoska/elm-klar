module Klar.Chart.Data exposing (..)

{-| Series, segments and coordinated category/date data constructors.
-}

import Klar.Chart.Numbers exposing (compact, dropTrailingZeros, firstJust, formatLabel, formatTick, formatValue, isWhole, missingOr, num, pct, percentText, roundTo, sanitize, smartFormat, stepDecimals, tickGutter, trimFraction)
import Klar.Chart.Types exposing (Attribute(..), Axis, Config, Data(..), Grid(..), LegendItem, PSeries, Piece, Point(..), PointSeries(..), Prepared, Segment(..), Series(..), SeriesKind(..), Slice, State(..), Texts)
import Klar.Date exposing (Date)
import Klar.Theme as Theme exposing (Tone(..))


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
    Data { categories = names, dates = [], series = list }


byDate : List Date -> List Series -> Data
byDate days list =
    Data { categories = [], dates = days, series = list }


noData : Data
noData =
    Data { categories = [], dates = [], series = [] }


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


withSize : Float -> Point -> Point
withSize size (Point p) =
    case sanitize size of
        Just finite ->
            if finite > 0 then
                Point { p | size = Just finite }

            else
                Point p

        Nothing ->
            Point p


withLabel : String -> Point -> Point
withLabel text (Point p) =
    Point { p | label = Just text }


{-| A series of points; a point whose x or y is not a finite number is dropped.
-}
pointSeries : String -> List Point -> PointSeries
pointSeries name points =
    PointSeries
        { name = name
        , points = List.filter (\(Point p) -> sanitize p.x /= Nothing && sanitize p.y /= Nothing) points
        , color = Nothing
        , tone = Nothing
        }


pointSlot : Int -> PointSeries -> PointSeries
pointSlot slot (PointSeries s) =
    PointSeries { s | color = Just slot }


pointTone : Tone -> PointSeries -> PointSeries
pointTone value (PointSeries s) =
    PointSeries { s | tone = Just value }


grid : { rows : List String, columns : List String, cells : List (List (Maybe Float)) } -> Grid
grid given =
    Grid { given | cells = List.map (List.map (Maybe.andThen sanitize)) given.cells }
