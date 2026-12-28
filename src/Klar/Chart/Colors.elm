module Klar.Chart.Colors exposing (..)

{-| Pure palette and semantic-tone class choices for series and scalar charts.
-}

import Klar.Chart.Types exposing (Attribute(..), Axis, Config, Data(..), LegendItem, PSeries, Piece, Prepared, Segment(..), Series(..), Slice, State(..), Texts)
import Klar.Internal as Internal
import Klar.Theme as Theme exposing (Tone(..))


colorClass : Maybe Tone -> Int -> Maybe Int -> Maybe Tone -> String
colorClass chartTone index slot seriesTone =
    case ( seriesTone, slot, chartTone ) of
        ( Just t, _, _ ) ->
            toneClass t

        ( Nothing, Just s, _ ) ->
            "klar-chart-s" ++ String.fromInt (modBy 8 (s - 1))

        ( Nothing, Nothing, Just t ) ->
            if index == 0 then
                toneClass t

            else
                "klar-chart-s" ++ String.fromInt (modBy 8 index)

        _ ->
            "klar-chart-s" ++ String.fromInt (modBy 8 index)


{-| The marker shape of a series: its second cue beside the color (WCAG 1.4.11),
so that two series are told apart without seeing their colors (and palette slot 4,
amber, is under 3:1 on white). It follows the palette slot when the series has one
(`withSlot`, `pointSlot`), otherwise its position in the list, so a series keeps its
shape when it keeps its color; a series with a tone takes the shape of its position.
Eight shapes in a fixed order, like the palette (compare the Highcharts symbols and
the MUI X mark shapes): circle, square, triangle, diamond, triangle pointing down,
plus, cross and star. The class sets `--_shape`, a `clip-path` the stylesheet uses
on the point, the scatter dot and the legend swatch.
-}
shapeClass : Int -> Maybe Int -> String
shapeClass index slot =
    let
        position =
            case slot of
                Just s ->
                    modBy 8 (s - 1)

                Nothing ->
                    modBy 8 index
    in
    case position of
        0 ->
            "klar-chart__shape--circle"

        1 ->
            "klar-chart__shape--square"

        2 ->
            "klar-chart__shape--triangle"

        3 ->
            "klar-chart__shape--diamond"

        4 ->
            "klar-chart__shape--triangle-down"

        5 ->
            "klar-chart__shape--plus"

        6 ->
            "klar-chart__shape--cross"

        _ ->
            "klar-chart__shape--star"


toneClass : Tone -> String
toneClass t =
    "klar-chart-t-" ++ Internal.toneSuffix t


toneClassFor : Config msg -> Maybe Tone -> String
toneClassFor _ maybeTone =
    case maybeTone of
        Just t ->
            toneClass t

        Nothing ->
            toneClass Primary
