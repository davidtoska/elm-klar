module Klar.Internal.Palette exposing
    ( Color
    , Spec
    , avatarDeclarations
    , avatarPairs
    , chartColors
    , contrast
    , css
    , declarations
    , hueDistance
    , scale
    , specs
    , stylesheetAvatars
    )

{-| The colors of the themes, computed in Elm.

A theme is a few numbers (a hue for the accent, a hue and a saturation for the
neutrals). The scales that the stylesheet is made of (`--klar-gray-*`,
`--klar-blue-*`, the status colors) are computed from them with fixed lightness
tables, one for each of light, dark, high contrast light and high contrast dark.
The semantic tokens (`--klar-text`, `--klar-surface`, ...) are left alone: they
point at the scales, so a new scale restyles every component.

The lightness tables are chosen so that the pairs of the library keep WCAG AA in
every theme; `tests/ThemeTest.elm` checks it for all of them.

The avatar colors and the categorical chart colors are computed here too, per
theme and mode (`avatarPairs`, `chartColors`), so that they keep away from the
accent of the theme and keep their contrast; `tests/FeedbackTest.elm` checks them
for every theme in both modes. The light mode of the first theme is the
stylesheet's own: its avatar colors come from the same rule, written into the
stylesheet by `Klar.Internal.Css.Display` (`stylesheetAvatars`), and its chart
colors need nothing from here.

-}


type alias Color =
    { h : Float, s : Float, l : Float }


type alias Spec =
    { key : String
    , name : String
    , accentHue : Float
    , accentSat : Float
    , neutralHue : Float
    , neutralSat : Float
    , strong : Bool
    , plain : Bool
    }


{-| The ten themes, in the order they are offered. The first one is the stylesheet
as it is: in light mode it adds nothing.
-}
specs : List Spec
specs =
    [ { key = "klar", name = "Klar", accentHue = 212, accentSat = 1, neutralHue = 213, neutralSat = 15, strong = False, plain = True }
    , { key = "ocean", name = "Ocean", accentHue = 196, accentSat = 0.95, neutralHue = 200, neutralSat = 14, strong = False, plain = False }
    , { key = "teal", name = "Teal", accentHue = 176, accentSat = 0.9, neutralHue = 180, neutralSat = 12, strong = False, plain = False }
    , { key = "indigo", name = "Indigo", accentHue = 234, accentSat = 1, neutralHue = 232, neutralSat = 14, strong = False, plain = False }
    , { key = "violet", name = "Violet", accentHue = 262, accentSat = 1, neutralHue = 260, neutralSat = 12, strong = False, plain = False }
    , { key = "plum", name = "Plum", accentHue = 292, accentSat = 0.75, neutralHue = 290, neutralSat = 9, strong = False, plain = False }
    , { key = "slate", name = "Slate", accentHue = 212, accentSat = 0.3, neutralHue = 212, neutralSat = 10, strong = False, plain = False }
    , { key = "graphite", name = "Graphite", accentHue = 220, accentSat = 0.05, neutralHue = 220, neutralSat = 3, strong = False, plain = False }
    , { key = "sand", name = "Sand", accentHue = 205, accentSat = 0.9, neutralHue = 38, neutralSat = 10, strong = False, plain = False }
    , { key = "contrast", name = "Contrast", accentHue = 220, accentSat = 1, neutralHue = 220, neutralSat = 0, strong = True, plain = False }
    ]



-- THE SCALES


neutralSteps : List String
neutralSteps =
    [ "25", "50", "100", "150", "200", "300", "400", "500", "600", "700", "800", "900" ]


accentSteps : List String
accentSteps =
    [ "50", "100", "200", "300", "400", "500", "600", "700", "800", "900" ]


statusSteps : List String
statusSteps =
    [ "50", "100", "500", "600", "700" ]


neutralLightness : Bool -> Bool -> List Float
neutralLightness strong dark =
    case ( strong, dark ) of
        ( False, False ) ->
            [ 98.5, 96.5, 94, 91.5, 88, 82, 66, 54, 42.5, 31, 21.5, 13 ]

        ( False, True ) ->
            [ 12, 10, 7.5, 19, 24, 33, 46, 58, 70, 80, 88, 94 ]

        ( True, False ) ->
            [ 99, 97, 94, 88, 58, 45, 40, 36, 25, 18, 12, 5 ]

        ( True, True ) ->
            [ 4, 0, 9, 22, 52, 66, 72, 78, 86, 92, 96, 100 ]


whiteLightness : Bool -> Bool -> Float
whiteLightness strong dark =
    case ( strong, dark ) of
        ( _, False ) ->
            100

        ( False, True ) ->
            14

        ( True, True ) ->
            7


accentLightness : Bool -> Bool -> List Float
accentLightness strong dark =
    case ( strong, dark ) of
        ( False, False ) ->
            [ 96, 92.5, 86, 75, 60, 47, 39, 31, 24, 17 ]

        ( False, True ) ->
            [ 16, 22, 30, 44, 58, 66, 71, 77, 83, 91 ]

        ( True, False ) ->
            [ 95, 90, 80, 60, 40, 30, 24, 19, 14, 9 ]

        ( True, True ) ->
            [ 8, 14, 24, 50, 68, 78, 84, 89, 93, 96 ]


accentSaturation : List Float
accentSaturation =
    [ 60, 62, 58, 55, 60, 62, 78, 82, 82, 82 ]


{-| Hue, saturation and the lightness of the steps 50, 100, 500, 600 and 700.
-}
statusColors : Bool -> Bool -> String -> ( Float, Float, List Float )
statusColors strong dark name =
    let
        lightness =
            case ( strong, dark ) of
                ( True, False ) ->
                    [ 94, 85, 30, 24, 18 ]

                ( False, True ) ->
                    [ 14, 20, 50, 63, 74 ]

                _ ->
                    [ 8, 16, 55, 68, 80 ]
    in
    case name of
        "green" ->
            ( 150, saturationOf strong dark 85 38, lightness )

        "amber" ->
            ( 40, saturationOf strong dark 95 65, lightness )

        _ ->
            ( 5, saturationOf strong dark 80 62, lightness )


saturationOf : Bool -> Bool -> Float -> Float -> Float
saturationOf strong dark forStrongLight forDark =
    if strong && not dark then
        forStrongLight

    else
        forDark


{-| Every color the theme sets, by token name without the `--klar-` (`gray-50`,
`blue-600`, `white`, `green-50`). A light theme that is not high contrast leaves out
the status colors: the stylesheet's own stay.
-}
scale : Spec -> Bool -> List ( String, Color )
scale spec dark =
    let
        neutralColor l =
            { h = spec.neutralHue
            , s =
                if dark && l > 60 then
                    spec.neutralSat * 0.6

                else
                    spec.neutralSat
            , l = l
            }

        neutrals =
            ( "white", neutralColor (whiteLightness spec.strong dark) )
                :: List.map2 (\step l -> ( "gray-" ++ step, neutralColor l ))
                    neutralSteps
                    (neutralLightness spec.strong dark)

        accents =
            List.map3
                (\step l s -> ( "blue-" ++ step, { h = spec.accentHue, s = min 100 (s * spec.accentSat), l = l } ))
                accentSteps
                (accentLightness spec.strong dark)
                accentSaturation

        status name =
            let
                ( h, s, lightness ) =
                    statusColors spec.strong dark name
            in
            List.map2 (\step l -> ( name ++ "-" ++ step, { h = h, s = s, l = l } )) statusSteps lightness
    in
    (neutrals
        ++ accents
        ++ (if dark || spec.strong then
                List.concatMap status [ "green", "amber", "red" ]

            else
                []
           )
    )
        |> (if dark then
                identity

            else
                fitLight
           )


{-| A light scale is drawn from lightness tables, but the same lightness is brighter
in some hues (yellow green, cyan) than in others. So the text steps are darkened
until the pairs of the library reach 4.6 : 1 (WCAG asks 4.5), and the steps after
them follow, so the order of the scale holds.
-}
fitLight : List ( String, Color ) -> List ( String, Color )
fitLight colors =
    let
        get name =
            colors
                |> List.filter (\( n, _ ) -> n == name)
                |> List.head
                |> Maybe.map Tuple.second
                |> Maybe.withDefault { h = 0, s = 0, l = 0 }

        white =
            get "white"

        gray50 =
            get "gray-50"

        gray100 =
            get "gray-100"

        blue50 =
            get "blue-50"

        darken ok c =
            if ok c || c.l <= 1 then
                c

            else
                darken ok { c | l = c.l - 0.5 }

        below gap previous c =
            if c.l > previous.l - gap then
                { c | l = previous.l - gap }

            else
                c

        gray600 =
            darken (\c -> contrast c gray100 >= 4.6 && contrast c white >= 4.6) (get "gray-600")

        gray700 =
            below 8 gray600 (get "gray-700")

        gray800 =
            below 8 gray700 (get "gray-800")

        gray900 =
            below 6 gray800 (get "gray-900")

        blue600 =
            darken
                (\c ->
                    contrast c white >= 4.6 && contrast c gray50 >= 4.6 && contrast c gray100 >= 4.6 && contrast c blue50 >= 4.6
                )
                (get "blue-600")

        blue700 =
            below 8 blue600 (get "blue-700")

        blue800 =
            below 7 blue700 (get "blue-800")

        blue900 =
            below 7 blue800 (get "blue-900")

        blue500 =
            darken (\c -> contrast c white >= 3.2) (below -8 blue600 (get "blue-500") |> (\c -> { c | l = min c.l (blue600.l + 8) }))

        updates =
            [ ( "gray-600", gray600 )
            , ( "gray-700", gray700 )
            , ( "gray-800", gray800 )
            , ( "gray-900", gray900 )
            , ( "blue-500", blue500 )
            , ( "blue-600", blue600 )
            , ( "blue-700", blue700 )
            , ( "blue-800", blue800 )
            , ( "blue-900", blue900 )
            ]
    in
    List.map
        (\( name, c ) ->
            case List.filter (\( n, _ ) -> n == name) updates |> List.head of
                Just ( _, fitted ) ->
                    ( name, fitted )

                Nothing ->
                    ( name, c )
        )
        colors



-- THE STYLE


{-| The custom properties of a theme in one mode; none for the light mode of the
first theme, which is the stylesheet as it is.
-}
declarations : Spec -> Bool -> List ( String, String )
declarations spec dark =
    if spec.plain && not dark then
        []

    else
        let
            colors =
                List.map (\( name, c ) -> ( "--klar-" ++ name, hsl c )) (scale spec dark)

            accent500 =
                scale spec dark
                    |> List.filter (\( name, _ ) -> name == "blue-500")
                    |> List.head
                    |> Maybe.map Tuple.second
                    |> Maybe.withDefault { h = spec.accentHue, s = 50, l = 50 }

            ring c alpha =
                "0 0 0 3px " ++ hsla c alpha

            neutral l =
                hsl { h = spec.neutralHue, s = spec.neutralSat, l = l }
        in
        if dark then
            colors
                ++ [ ( "--klar-surface-hover"
                     , neutral
                        (if spec.strong then
                            14

                         else
                            17
                        )
                     )
                   , ( "--klar-surface-active"
                     , neutral
                        (if spec.strong then
                            20

                         else
                            21
                        )
                     )
                   , ( "--klar-code-bg"
                     , neutral
                        (if spec.strong then
                            0

                         else
                            6
                        )
                     )
                   , ( "--klar-code-text", neutral 88 )
                   , ( "--klar-overlay", "rgba(0, 0, 0, 0.6)" )
                   , ( "--klar-overlay-page", "color-mix(in srgb, black 60%, var(--klar-bg))" )
                   , ( "--klar-tint-hover", "rgba(255, 255, 255, 0.08)" )
                   , ( "--klar-tint-border", "rgba(255, 255, 255, 0.12)" )
                   , ( "--klar-highlight", "hsl(45 60% 22%)" )
                   , ( "--klar-shadow-xs", "0 1px 1px rgba(0, 0, 0, 0.3)" )
                   , ( "--klar-shadow-sm", "0 1px 2px rgba(0, 0, 0, 0.4), 0 1px 1px rgba(0, 0, 0, 0.3)" )
                   , ( "--klar-shadow-md", "0 4px 12px rgba(0, 0, 0, 0.5), 0 1px 3px rgba(0, 0, 0, 0.35)" )
                   , ( "--klar-shadow-lg", "0 12px 32px rgba(0, 0, 0, 0.6), 0 2px 6px rgba(0, 0, 0, 0.4)" )
                   , ( "--klar-focus-ring", ring accent500 0.4 )
                   , ( "--klar-focus-ring-danger", "0 0 0 3px hsla(5, 62%, 60%, 0.4)" )
                   , ( "--klar-chart-hover", "rgba(255, 255, 255, 0.06)" )
                   , ( "color-scheme", "dark" )
                   ]
                ++ categorical spec dark

        else
            colors ++ [ ( "--klar-focus-ring", ring accent500 0.25 ) ] ++ categorical spec dark


{-| The avatar and chart tokens of a theme in one mode.
-}
categorical : Spec -> Bool -> List ( String, String )
categorical spec dark =
    avatarDeclarations spec dark
        ++ List.map (\( name, c ) -> ( "--klar-" ++ name, hsl c )) (chartColors spec dark)


{-| The avatar tokens of a theme in one mode, `--klar-avatar-0-bg` to
`--klar-avatar-7-fg`, from `avatarPairs`.
-}
avatarDeclarations : Spec -> Bool -> List ( String, String )
avatarDeclarations spec dark =
    List.concat
        (List.indexedMap
            (\i ( ground, ink ) ->
                [ ( "--klar-avatar-" ++ String.fromInt i ++ "-bg", hsl ground )
                , ( "--klar-avatar-" ++ String.fromInt i ++ "-fg", hsl ink )
                ]
            )
            (avatarPairs spec dark)
        )


{-| The avatar tokens of the first theme (Klar) in light mode, as lines of CSS
declarations for the `:root` rule of the stylesheet, so that the default look
follows the same rule as every theme (no hue within 40 degrees of the accent,
4.6 : 1 for the initials).
-}
stylesheetAvatars : String
stylesheetAvatars =
    case specs of
        first :: _ ->
            avatarDeclarations first False
                |> List.map (\( name, value ) -> "  " ++ name ++ ": " ++ value ++ ";\n")
                |> String.concat

        [] ->
            ""



-- AVATARS


{-| The eight avatar colors of a theme in one mode, as (background, ink), in the
order of `--klar-avatar-0` to `--klar-avatar-7`. Slot 0 is the accent (a calm blue
when the accent has hardly any color, as in Graphite), slot 1 the neutral gray,
and slots 2 to 7 are fixed hues (green, cyan, indigo, sand, amber, rose). A hue
that is closer than 40 degrees to the accent is replaced by one of a reserve
(violet, plum, olive, sky, terracotta, pink) that is far enough from the accent
and from the hues already taken, so that no two people share a look with the
accent. The ink is moved away from the background until the pair has 4.6 : 1.
-}
avatarPairs : Spec -> Bool -> List ( Color, Color )
avatarPairs spec dark =
    let
        first =
            avatarAccent spec

        chosen =
            List.foldl
                (\candidate taken ->
                    if hueDistance candidate.h first.h >= 40 then
                        taken ++ [ candidate ]

                    else
                        taken
                            ++ (avatarReserve
                                    |> List.filter
                                        (\r ->
                                            hueDistance r.h first.h
                                                >= 40
                                                && List.all (\t -> hueDistance r.h t.h >= 25) taken
                                                && not (List.member r taken)
                                        )
                                    |> List.take 1
                               )
                )
                []
                avatarHues

        neutral =
            { h = spec.neutralHue, s = min 18 spec.neutralSat }
    in
    List.map (avatarPair spec.strong dark) (first :: neutral :: chosen)


type alias Hue =
    { h : Float, s : Float }


avatarAccent : Spec -> Hue
avatarAccent spec =
    if spec.accentSat < 0.5 then
        { h = 212, s = 45 }

    else
        { h = spec.accentHue, s = 55 }


avatarHues : List Hue
avatarHues =
    [ { h = 150, s = 40 }
    , { h = 187, s = 45 }
    , { h = 232, s = 45 }
    , { h = 45, s = 35 }
    , { h = 32, s = 80 }
    , { h = 352, s = 45 }
    ]


avatarReserve : List Hue
avatarReserve =
    [ { h = 275, s = 40 }
    , { h = 310, s = 35 }
    , { h = 95, s = 35 }
    , { h = 200, s = 50 }
    , { h = 15, s = 50 }
    , { h = 330, s = 45 }
    ]


avatarPair : Bool -> Bool -> Hue -> ( Color, Color )
avatarPair strong dark hue =
    let
        ( groundL, inkL ) =
            case ( strong, dark ) of
                ( False, False ) ->
                    ( 91, 32 )

                ( False, True ) ->
                    ( 24, 82 )

                ( True, False ) ->
                    ( 93, 22 )

                ( True, True ) ->
                    ( 14, 88 )

        ground =
            { h = hue.h
            , s =
                if dark then
                    hue.s * 0.7

                else
                    hue.s
            , l = groundL
            }

        step =
            if dark then
                1

            else
                -1

        fit ink =
            if contrast ink ground >= 4.6 || ink.l <= 1 || ink.l >= 99 then
                ink

            else
                fit { ink | l = ink.l + step }
    in
    ( ground, fit { h = hue.h, s = min 70 (hue.s * 1.2), l = inkL } )


{-| How far apart two hues are on the color wheel, from 0 to 180 degrees.
-}
hueDistance : Float -> Float -> Float
hueDistance a b =
    let
        d =
            abs (a - b) - 360 * toFloat (floor (abs (a - b) / 360))
    in
    min d (360 - d)



-- CHARTS


{-| The categorical chart colors a theme sets, by token name without the
`--klar-` (`chart-1` ...); the others stay as the stylesheet has them. The
stylesheet draws slots 1, 3 and 7 from the accent scale, which is gray when the
accent has hardly any color (Graphite, Slate): those themes get a calm blue for
them instead, so that five series are not five grays. Slot 2 is green, which is
too close to an accent within 40 degrees of it (Teal): those themes get a violet
for it instead. Slot 3 is the light accent step (400), which is under 3:1 on the
white surface for an accent that is bright at that lightness (Ocean, Teal, Sand):
in a light mode it is darkened in its own hue until it reaches 3:1 (WCAG 1.4.11),
so it stays the accent and stays lighter than slot 1.
-}
chartColors : Spec -> Bool -> List ( String, Color )
chartColors spec dark =
    let
        accentSlots =
            if spec.accentSat < 0.5 then
                let
                    blue step =
                        scale { spec | accentHue = 212, accentSat = 1 } dark
                            |> List.filter (\( name, _ ) -> name == "blue-" ++ step)
                            |> List.map Tuple.second
                in
                List.map2 (\slot c -> ( slot, c ))
                    [ "chart-1", "chart-3", "chart-7" ]
                    (List.concatMap blue [ "600", "400", "300" ])

            else
                []

        greenSlot =
            if hueDistance spec.accentHue 150 < 40 then
                [ ( "chart-2"
                  , { h = 275
                    , s = 50
                    , l =
                        if dark then
                            68

                        else
                            52
                    }
                  )
                ]

            else
                []

        scaled step =
            scale spec dark
                |> List.filter (\( name, _ ) -> name == step)
                |> List.head
                |> Maybe.map Tuple.second

        slot3 =
            case List.filter (\( slot, _ ) -> slot == "chart-3") accentSlots of
                ( _, c ) :: _ ->
                    Just c

                [] ->
                    scaled "blue-400"

        darken surface c =
            if contrast c surface >= 3.05 || c.l <= 1 then
                c

            else
                darken surface { c | l = c.l - 0.5 }

        fittedSlot3 =
            case ( dark, slot3, scaled "white" ) of
                ( False, Just c, Just surface ) ->
                    let
                        fitted =
                            darken surface c
                    in
                    if fitted == c then
                        []

                    else
                        [ ( "chart-3", fitted ) ]

                _ ->
                    []

        withoutSlot3 =
            if List.isEmpty fittedSlot3 then
                accentSlots

            else
                List.filter (\( slot, _ ) -> slot /= "chart-3") accentSlots
    in
    withoutSlot3 ++ greenSlot ++ fittedSlot3


{-| One `:root` rule from declarations, or nothing when there are none.
-}
css : List ( String, String ) -> String
css pairs =
    if List.isEmpty pairs then
        ""

    else
        ":root{" ++ String.join ";" (List.map (\( k, v ) -> k ++ ":" ++ v) pairs) ++ "}"


hsl : Color -> String
hsl c =
    "hsl(" ++ number c.h ++ " " ++ number c.s ++ "% " ++ number c.l ++ "%)"


hsla : Color -> Float -> String
hsla c alpha =
    "hsl(" ++ number c.h ++ " " ++ number c.s ++ "% " ++ number c.l ++ "% / " ++ number alpha ++ ")"


number : Float -> String
number x =
    String.fromFloat (toFloat (round (x * 100)) / 100)



-- CONTRAST


{-| The contrast ratio of two colors, as WCAG 2 defines it (1 to 21).
-}
contrast : Color -> Color -> Float
contrast a b =
    let
        la =
            luminance a

        lb =
            luminance b
    in
    (max la lb + 0.05) / (min la lb + 0.05)


luminance : Color -> Float
luminance c =
    let
        ( r, g, b ) =
            toRgb c

        channel v =
            if v <= 0.03928 then
                v / 12.92

            else
                ((v + 0.055) / 1.055) ^ 2.4
    in
    0.2126 * channel r + 0.7152 * channel g + 0.0722 * channel b


toRgb : Color -> ( Float, Float, Float )
toRgb c =
    let
        s =
            c.s / 100

        l =
            c.l / 100

        a =
            s * min l (1 - l)

        f n =
            let
                x =
                    n + c.h / 30

                k =
                    x - 12 * toFloat (floor (x / 12))
            in
            l - a * max -1 (min (min (k - 3) (9 - k)) 1)
    in
    ( f 0, f 8, f 4 )
