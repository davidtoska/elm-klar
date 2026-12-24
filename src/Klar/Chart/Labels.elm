module Klar.Chart.Labels exposing
    ( Label
    , buckets
    , categorySets
    , choose
    , endRoom
    , make
    , textWidth
    , thinTicks
    , view
    , wrapsInTwo
    )

{-| The labels under every chart (categories, days, moments, heat map columns, the values of
a horizontal bar chart and of a scatter chart), by one rule: no label is cut and no two are
closer than `gap` pixels, at any width of the plot, and each is centred under its own place.

A chart has no state and no JavaScript, so Elm cannot know the width of the plot. It works
with `buckets` of widths instead: for each bucket it picks, from the caller's sets of labels
(the fullest first), the first one whose labels keep their distance at the narrowest plot of
that bucket, with the width of each text estimated from its letters (`textWidth`, on the wide
side). The labels of all the picked sets are drawn, each with `klar-chart__xlabel--off-<b>`
for the buckets that leave it out, and the container queries of `css/Display.css` (on
`.klar-chart__x`, which is as wide as the plot) hide those.

Eight categories or fewer first try two lines (`klar-chart__xlabels--two-<b>`, each label as
wide as its slot) before any of them is left out.

The text of a label may stick out of the plot a little, over the empty corner under the value
axis on the left and the frame's padding on the right, but never past the chart: near an edge
a label moves inward (`left: clamp(...)`) by what does not fit there. `fits` counts with the
same movement as the stylesheet.

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Chart.Numbers exposing (pct)
import Klar.Internal as Internal


{-| A label at `x` percent of the plot; `full` is its tooltip ("" for none) and `width` the
estimated width of its text (`textWidth`). Made with `make`.
-}
type alias Label =
    { x : Float
    , full : String
    , text : String
    , width : Float
    }


make : Float -> String -> String -> Label
make x full text =
    { x = x, full = full, text = text, width = textWidth text }


{-| The widths of the plot (px) at which the buckets start; a plot narrower than the first
counts as the first. Keep in step with the container queries of `.klar-chart__xlabels` in
`css/Display.css`.
-}
buckets : List Float
buckets =
    [ 100, 160, 200, 240, 280, 330, 390, 460, 540, 640, 760, 900 ]


{-| The least distance between two labels.
-}
gap : Float
gap =
    8


{-| The widest a label is drawn on one line (`max-width` in the stylesheet). A longer name
ends in an ellipsis; its tooltip and the data table have it whole.
-}
widest : Float
widest =
    160


{-| How far a label may reach left of the plot: the gutter of the value axis is at least
28 pixels wide, and its corner beside the labels is empty.
-}
startRoom : Float
startRoom =
    24


{-| The width in pixels of a text at the 11px axis size, a little on the wide side in the
fonts of `--klar-font`, so that what Elm finds room for has room.
-}
textWidth : String -> Float
textWidth text =
    String.foldl (\c sum -> sum + charWidth c) 2 text


charWidth : Char -> Float
charWidth c =
    case c of
        ' ' ->
            3.7

        '\u{00A0}' ->
            3.7

        '\u{202F}' ->
            3.7

        '.' ->
            3.7

        ',' ->
            3.7

        ':' ->
            3.7

        'i' ->
            3.7

        'j' ->
            3.7

        'l' ->
            3.7

        'I' ->
            3.7

        'f' ->
            4.8

        'r' ->
            4.8

        't' ->
            4.8

        '-' ->
            4.8

        'm' ->
            10

        'w' ->
            10

        'M' ->
            10

        'W' ->
            10.8

        '%' ->
            10

        _ ->
            if Char.isDigit c then
                6.5

            else if Char.isLower c then
                6.3

            else if Char.isUpper c then
                7.7

            else if Char.toCode c >= 0x2E80 then
                11.5

            else
                7.5


{-| The right padding of the frame (px) that lets the last label stand centred under a tick
at the right edge of the plot: half its width, between the usual 18 and 96 pixels.
-}
endRoom : List String -> Int
endRoom texts =
    texts
        |> List.map (\text -> textWidth text / 2 + 4)
        |> List.maximum
        |> Maybe.withDefault 18
        |> ceiling
        |> clamp 18 96


{-| Whether labels, from left to right, keep their distance on a plot of `plotPx`.
-}
fits : Float -> Float -> List Label -> Bool
fits end plotPx labels =
    let
        boxOf label =
            let
                width =
                    min (min widest plotPx) label.width

                centre =
                    label.x
                        / 100
                        * plotPx
                        |> min (plotPx + end - 2 - width / 2)
                        |> max (width / 2 - startRoom)
            in
            ( centre - width / 2, centre + width / 2 )

        step label ( before, fine ) =
            let
                ( left, right ) =
                    boxOf label
            in
            ( Just right
            , fine
                && (case before of
                        Just edge ->
                            left - edge >= gap

                        Nothing ->
                            True
                   )
            )
    in
    List.foldl step ( Nothing, True ) labels |> Tuple.second


{-| Whether every text goes in one or two lines of `room` pixels, broken at its spaces.
-}
wrapsInTwo : Float -> List String -> Bool
wrapsInTwo room texts =
    let
        lines text =
            String.words text
                |> List.foldl
                    (\word ( count, used ) ->
                        let
                            width =
                                textWidth word
                        in
                        if width > room then
                            ( 99, 0 )

                        else if used > 0 && used + textWidth " " + width <= room then
                            ( count, used + textWidth " " + width )

                        else
                            ( count + 1, width )
                    )
                    ( 0, 0 )
                |> Tuple.first
    in
    List.all (\text -> lines text <= 2) texts


{-| What the labels of a bucket are: a set of labels on one line, or all categories on two.
-}
type Choice
    = OneLine (List Label)
    | TwoLines


{-| The choice of each bucket. `slots` is the number of categories when the first set names
every one of them in slots of equal width (they may then go on two lines).
-}
choose : { slots : Maybe Int, end : Int } -> List (List Label) -> List ( Bool, List Label )
choose options sets =
    let
        fullest =
            List.head sets |> Maybe.withDefault []

        texts =
            List.map .text fullest

        whole =
            List.all (\label -> label.width <= widest) fullest

        end =
            toFloat options.end

        oneLine plotPx =
            case List.filter (fits end plotPx) sets of
                found :: _ ->
                    OneLine found

                [] ->
                    -- a single label always fits
                    OneLine (List.take 1 (List.reverse fullest))

        choice plotPx =
            case options.slots of
                Just n ->
                    if n > 8 || n /= List.length fullest || (whole && fits end plotPx fullest) then
                        oneLine plotPx

                    else if wrapsInTwo (plotPx / toFloat n - gap) texts then
                        TwoLines

                    else
                        oneLine plotPx

                Nothing ->
                    oneLine plotPx
    in
    buckets
        |> List.map
            (\plotPx ->
                case choice plotPx of
                    OneLine labels ->
                        ( False, labels )

                    TwoLines ->
                        ( True, fullest )
            )


{-| The labels as elements. `slots` as in `choose`;
`end` is the right padding of the frame (`endRoom`, 18 without one).
-}
view : { slots : Maybe Int, end : Int } -> List (List Label) -> List (Html msg)
view options sets =
    let
        chosen =
            choose options sets

        twoClasses =
            chosen
                |> List.indexedMap
                    (\b ( two, _ ) ->
                        if two then
                            "klar-chart__xlabels--two-" ++ String.fromInt b

                        else
                            ""
                    )

        drawn =
            List.foldl
                (\( _, labels ) found ->
                    found ++ List.filter (\label -> not (List.member label found)) labels
                )
                []
                (List.reverse chosen)
                |> List.sortBy .x

        offClasses label =
            List.indexedMap
                (\b ( _, labels ) ->
                    if List.member label labels then
                        ""

                    else
                        "klar-chart__xlabel--off-" ++ String.fromInt b
                )
                chosen

        element label =
            Html.span
                [ Internal.cls ("klar-chart__xlabel" :: "klar-tabular" :: offClasses label)
                , Internal.styleVars
                    [ ( "--klar-x", pct label.x )
                    , ( "--klar-w", Internal.px (ceiling (min widest label.width)) )
                    ]
                , Internal.attrIf (label.full /= "") (Attr.title label.full)
                ]
                [ Html.text label.text ]
    in
    if List.isEmpty drawn then
        []

    else
        [ Html.div
            [ Internal.cls ("klar-chart__xlabels" :: twoClasses)
            , Internal.styleVars [ ( "--klar-n", String.fromInt (Maybe.withDefault 1 options.slots) ) ]
            ]
            (List.map element drawn)
        ]


{-| The sets of labels for `n` categories in slots of equal width, the fullest first: every
`every`-th category (the `maxLabels` thinning), then every next one more seldom, down to the
last category alone. A set has the first category, every `k`-th after it and always the last
(usually the most recent period).
-}
categorySets : Int -> Int -> (Int -> String) -> (Int -> String) -> List (List Label)
categorySets n every fullAt textAt =
    let
        least =
            clamp 1 (max 1 n) every

        most =
            ceiling (toFloat n / toFloat least)

        -- With many categories only the steps that change how many labels there are.
        steps =
            if n <= 60 then
                List.range least n

            else
                List.range 1 most
                    |> List.reverse
                    |> List.map (\count -> max least (ceiling (toFloat n / toFloat count)))
                    |> dedupe

        shown k i =
            i == n - 1 || (n - 1 - i >= k)

        labelOf i =
            make ((toFloat i + 0.5) / toFloat n * 100) (fullAt i) (textAt i)

        setOf k =
            (List.range 0 ((n - 1) // k) |> List.map ((*) k) |> List.filter (\i -> i < n - 1 && shown k i))
                ++ [ n - 1 ]
                |> List.map labelOf
    in
    if n < 1 then
        []

    else
        List.map setOf steps


{-| The sets of labels for the ticks of a value axis, the fullest first: every tick, every
second one, every third and so on, always with the tick of zero when there is one.
-}
thinTicks : (a -> Bool) -> List a -> List (List a)
thinTicks isZero ticks =
    let
        anchor =
            ticks
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, tick ) -> isZero tick)
                |> List.head
                |> Maybe.map Tuple.first
                |> Maybe.withDefault 0
    in
    List.range 1 (max 1 (List.length ticks))
        |> List.map
            (\k ->
                ticks
                    |> List.indexedMap Tuple.pair
                    |> List.filter (\( i, _ ) -> modBy k (i - anchor) == 0)
                    |> List.map Tuple.second
            )


dedupe : List Int -> List Int
dedupe values =
    List.foldr
        (\v kept ->
            if List.head kept == Just v then
                kept

            else
                v :: kept
        )
        []
        values
