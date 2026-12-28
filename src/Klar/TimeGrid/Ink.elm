module Klar.TimeGrid.Ink exposing (darkText, contrast, eventVars, backgroundVars)

{-| The look of an event with a color of the application (`TimeGrid.color`): filled
with the color as it is, in light and dark mode alike, with the text in whichever of
black and white reads better on it. Pure, so it is tested without a view. Not exposed.

The fill is data, the same in every theme, so the ink is too: plain black or white,
written next to the fill as a custom property, never a token of the theme (the
theme's white and darkest gray change with the theme). The choice is the WCAG 2
contrast ratio of each against the fill (relative luminance of sRGB): the larger
wins, black on a tie. Every fill then reads at 4.58:1 or more (the worst fill, a
middle gray, has that with both), the WCAG AA level for small text, so the title,
the time and the detail line are all drawn in that ink.

@docs darkText, contrast, eventVars, backgroundVars

-}

import Klar.Color as Color exposing (Color)


{-| Is black the more readable ink on this fill?
-}
darkText : Color -> Bool
darkText color =
    let
        fill =
            luminance color
    in
    ratio fill 0 >= ratio fill 1


{-| The contrast ratio (1 to 21) of the chosen ink on the fill.
-}
contrast : Color -> Float
contrast color =
    let
        fill =
            luminance color
    in
    max (ratio fill 0) (ratio fill 1)


{-| The custom properties of an event element with this fill: the fill and the ink.
-}
eventVars : Maybe Color -> List ( String, String )
eventVars given =
    case given of
        Just color ->
            [ ( "--klar-time-grid-event-color", Color.toHex color )
            , ( "--klar-time-grid-event-ink"
              , if darkText color then
                    "#000000"

                else
                    "#ffffff"
              )
            ]

        Nothing ->
            []


{-| The custom property of a background range with this color (its tint and edge).
-}
backgroundVars : Maybe Color -> List ( String, String )
backgroundVars given =
    case given of
        Just color ->
            [ ( "--klar-time-grid-background-color", Color.toHex color ) ]

        Nothing ->
            []



-- WCAG


ratio : Float -> Float -> Float
ratio a b =
    (max a b + 0.05) / (min a b + 0.05)


luminance : Color -> Float
luminance color =
    let
        c =
            Color.toRgb color
    in
    0.2126 * channel c.red + 0.7152 * channel c.green + 0.0722 * channel c.blue


channel : Int -> Float
channel value =
    let
        s =
            toFloat value / 255
    in
    if s <= 0.04045 then
        s / 12.92

    else
        ((s + 0.055) / 1.055) ^ 2.4
