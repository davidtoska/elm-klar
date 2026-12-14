module Klar.Chart.Annotations exposing (Notes, Placed, notes, place, placeAll, sentences, view, withNotes, xOfIndex)

{-| Annotations (`Chart.annotationAt`, `Chart.annotationOn`): where they sit on the
category or time axis, how they are drawn and how they are said.

An annotation is placed at a percentage of the plot's width with the same geometry as
the categories: a category at the middle of its slot, a moment on a `times` or `dates`
axis between the two categories that bracket it in time, by linear interpolation of
their positions (before the first or after the last, along the first or last step).
That is right for the time placement (`Preparation.placement`) and for a layout by
index (a combo chart, uneven or unsorted moments), since it is piecewise linear
between neighbours either way. A moment on a `dates` axis is taken to its day in the
zone of the settings and sits on that day. An annotation that does not fit the axis
(a category on a time axis, a moment on a category axis, a category name that is not
there) is left out everywhere. One a little before the first or after the last moment
falls in the plot's margin and is drawn; one outside the plot (well before the first
or after the last moment) is not drawn but is said in the trend note.

The lines are `aria-hidden`: a screen reader hears each annotation in the trend note,
and, through the keyboard, in the tooltip of the category nearest to it.

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Chart.Numbers exposing (pct)
import Klar.Chart.Preparation exposing (Placement, categoryAt, fullTime, xAtIndex)
import Klar.Chart.Texts exposing (annotationSentence, annotationTip)
import Klar.Chart.TimeAxis as TimeAxis
import Klar.Chart.Types exposing (Annotation(..), AnnotationAt(..), Config, Prepared)
import Klar.Date as Date
import Klar.Format as Format
import Klar.Internal as Internal
import Klar.Settings as Settings


{-| An annotation placed: `x` in percent of the plot's width (may be outside 0 to 100),
its label and its place on the axis in words.
-}
type alias Placed =
    { x : Float
    , label : String
    , place : String
    }


{-| The tooltip lines added to categories: pairs of a category index and a line.
-}
type alias Notes =
    List ( Int, String )


{-| The x (percent) of the middle of a category's slot.
-}
xOfIndex : Prepared -> Maybe Placement -> Int -> Float
xOfIndex prepared placed i =
    case placed of
        Just p ->
            xAtIndex p i

        Nothing ->
            (toFloat i + 0.5) / toFloat (max 1 prepared.n) * 100


place : Config msg -> Prepared -> Maybe Placement -> Annotation -> Maybe Placed
place config prepared placed (Annotation a) =
    case a.at of
        AtCategory name ->
            if List.isEmpty config.dates && List.isEmpty config.times then
                List.range 0 (prepared.n - 1)
                    |> List.filter (\i -> categoryAt prepared i == name)
                    |> List.head
                    |> Maybe.map (\i -> { x = xOfIndex prepared placed i, label = a.label, place = name })

            else
                Nothing

        AtMoment moment ->
            let
                zone =
                    Settings.zone config.settings
            in
            if not (List.isEmpty config.times) then
                interpolate prepared
                    placed
                    (List.map (TimeAxis.secondsOf >> toFloat) config.times)
                    (toFloat (TimeAxis.secondsOf moment))
                    |> Maybe.map (\x -> { x = x, label = a.label, place = fullTime config moment })

            else if not (List.isEmpty config.dates) then
                let
                    day =
                        Date.fromPosix zone moment
                in
                interpolate prepared
                    placed
                    (List.map (Date.toEpochDay >> toFloat) config.dates)
                    (toFloat (Date.toEpochDay day))
                    |> Maybe.map (\x -> { x = x, label = a.label, place = Format.date config.locale day })

            else
                Nothing


{-| The x of `value` on a scale of one value per category: sorted by value, linear
between the two neighbours that bracket it; before the first or after the last, along
the first or last step. Equal neighbours make no step. A scale of one value (or of
equal values) places only that value.
-}
interpolate : Prepared -> Maybe Placement -> List Float -> Float -> Maybe Float
interpolate prepared placed scale value =
    let
        sorted =
            List.indexedMap (\i v -> ( v, xOfIndex prepared placed i )) scale
                |> List.sortBy Tuple.first

        steps =
            List.map2 Tuple.pair sorted (List.drop 1 sorted)
                |> List.filter (\( ( a, _ ), ( b, _ ) ) -> b > a)

        along ( ( a, xa ), ( b, xb ) ) =
            xa + (value - a) * (xb - xa) / (b - a)
    in
    if List.length scale /= prepared.n then
        Nothing

    else
        case steps of
            [] ->
                case sorted of
                    ( v, x ) :: _ ->
                        if value == v then
                            Just x

                        else
                            Nothing

                    [] ->
                        Nothing

            (( ( first, _ ), _ ) as firstStep) :: _ ->
                case List.filter (\( ( a, _ ), ( b, _ ) ) -> a <= value && value <= b) steps |> List.head of
                    Just step ->
                        Just (along step)

                    Nothing ->
                        if value < first then
                            Just (along firstStep)

                        else
                            List.reverse steps |> List.head |> Maybe.map along


placeAll : Config msg -> Prepared -> Maybe Placement -> List Placed
placeAll config prepared placed =
    List.filterMap (place config prepared placed) config.annotations


inside : Placed -> Bool
inside a =
    a.x >= -0.001 && a.x <= 100.001


{-| The annotations in words, for the trend note, in the order given.
-}
sentences : Config msg -> Prepared -> Maybe Placement -> List String
sentences config prepared placed =
    List.map (\a -> annotationSentence config.locale a.label a.place) (placeAll config prepared placed)


{-| For each annotation inside the plot, a tooltip line on the nearest of the
`candidates` (the category indexes that have a slot).
-}
notes : Config msg -> Prepared -> Maybe Placement -> List Int -> Notes
notes config prepared placed candidates =
    placeAll config prepared placed
        |> List.filter inside
        |> List.filterMap
            (\a ->
                candidates
                    |> List.map (\i -> ( abs (xOfIndex prepared placed i - a.x), i ))
                    |> List.sortBy Tuple.first
                    |> List.head
                    |> Maybe.map (\( _, i ) -> ( i, annotationTip config.locale a.label ))
            )


{-| A category's tooltip with the lines of the annotations nearest to it.
-}
withNotes : Notes -> Int -> String -> String
withNotes list i tip =
    String.join "\n"
        (tip
            :: List.filterMap
                (\( at, text ) ->
                    if at == i then
                        Just text

                    else
                        Nothing
                )
                list
        )


{-| The annotation lines of the plot, left to right. A label sits right of its line, or
left of it past two thirds of the plot (`--flip`); a label closer than 12 % to the one
before it goes one row down (`--low`), so two near labels do not cover each other.
-}
view : Config msg -> Prepared -> Maybe Placement -> Html msg
view config prepared placed =
    let
        drawn =
            placeAll config prepared placed
                |> List.filter inside
                |> List.sortBy .x

        flipped a =
            a.x > 66

        -- two labels that face each other (the first right of its line, the second
        -- flipped to the left of its own) need twice the room
        rows =
            List.foldl
                (\a ( acc, previous ) ->
                    let
                        low =
                            case previous of
                                Just ( before, wasLow ) ->
                                    not wasLow
                                        && (a.x
                                                - before.x
                                                < (if flipped a && not (flipped before) then
                                                    24

                                                   else
                                                    12
                                                  )
                                           )

                                Nothing ->
                                    False
                    in
                    ( ( a, low ) :: acc, Just ( a, low ) )
                )
                ( [], Nothing )
                drawn
                |> Tuple.first
                |> List.reverse
    in
    if List.isEmpty drawn then
        Html.text ""

    else
        Html.div [ Internal.cls [ "klar-chart__annotations" ], Attr.attribute "aria-hidden" "true" ]
            (List.map
                (\( a, low ) ->
                    Html.div
                        [ Internal.cls
                            [ "klar-chart__annotation"
                            , if flipped a then
                                "klar-chart__annotation--flip"

                              else
                                ""
                            , if low then
                                "klar-chart__annotation--low"

                              else
                                ""
                            ]
                        , Internal.styleVars [ ( "left", pct (clamp 0 100 a.x) ) ]
                        , Attr.title
                            (if a.label == "" then
                                a.place

                             else
                                a.label ++ " (" ++ a.place ++ ")"
                            )
                        ]
                        (if a.label == "" then
                            []

                         else
                            [ Html.span [ Internal.cls [ "klar-chart__annotation-label" ] ] [ Html.text a.label ] ]
                        )
                )
                rows
            )
