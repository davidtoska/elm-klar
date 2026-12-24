module ChartLabelsTest exposing (suite)

{-| The labels under a chart (`Klar.Chart.Labels`): at the narrowest plot of every bucket no
two labels are closer than 8 pixels, a label never leaves the chart, a few categories go on
two lines before one is left out, and a time axis takes the next coarser step.
-}

import Expect
import Fuzz
import Klar.Chart.Labels as Labels exposing (Label)
import Klar.Chart.TimeAxis as TimeAxis
import Klar.Date as Date
import Klar.Locale as Locale
import Test exposing (Test, describe, fuzz2, test)
import Time


options : { slots : Maybe Int, end : Int }
options =
    { slots = Nothing, end = 18 }


{-| The left and right edge of each label as the stylesheet places it.
-}
boxes : Float -> List Label -> List ( Float, Float )
boxes plotPx labels =
    List.map
        (\label ->
            let
                half =
                    min 160 (min plotPx label.width) / 2

                centre =
                    max (half - 24) (min (plotPx + 16 - half) (label.x / 100 * plotPx))
            in
            ( centre - half, centre + half )
        )
        labels


apart : Float -> List Label -> Bool
apart plotPx labels =
    let
        found =
            boxes plotPx labels
    in
    List.all identity (List.map2 (\( _, right ) ( left, _ ) -> left - right >= 7.99) found (List.drop 1 found))
        && List.all (\( left, right ) -> left >= -24.01 && right <= plotPx + 16.01) found


textsAt : Int -> List ( Bool, List Label ) -> List String
textsAt bucket chosen =
    List.drop bucket chosen |> List.head |> Maybe.map (Tuple.second >> List.map .text) |> Maybe.withDefault []


ages : List String
ages =
    [ "Not due", "1-30 days", "31-60 days", "61-90 days", "Over 90 days" ]


categories : List String -> List (List Label)
categories texts =
    let
        at i =
            List.drop i texts |> List.head |> Maybe.withDefault ""
    in
    Labels.categorySets (List.length texts) 1 at at


timeSets : Int -> Int -> List (List Label)
timeSets count minutes =
    let
        end =
            1797165060000

        moments =
            List.range 0 (count - 1) |> List.map (\i -> Time.millisToPosix (end - (count - 1 - i) * minutes * 60000))

        span =
            toFloat (count * minutes * 60)

        first =
            toFloat (TimeAxis.secondsOf (Time.millisToPosix (end - (count - 1) * minutes * 60000)))
    in
    TimeAxis.timeTickSets Locale.en Time.utc 12 moments
        |> List.map (List.map (\tick -> Labels.make ((toFloat tick.second - first + toFloat (minutes * 30)) / span * 100) "" tick.label))


suite : Test
suite =
    describe "Klar.Chart.Labels"
        [ fuzz2 (Fuzz.intRange 1 90) (Fuzz.intRange 1 40) "category labels keep their distance and stay in the chart" <|
            \n letters ->
                List.range 1 n
                    |> List.map (\i -> String.repeat (1 + modBy letters (i * 7)) "a")
                    |> categories
                    |> Labels.choose options
                    |> List.map2 (\plotPx ( _, labels ) -> not (List.isEmpty labels) && apart plotPx labels) Labels.buckets
                    |> List.all identity
                    |> Expect.equal True
        , fuzz2 (Fuzz.intRange 2 400) (Fuzz.oneOfValues [ 1, 5, 15, 60, 240, 1440 ]) "time labels keep their distance and stay in the chart" <|
            \count minutes ->
                timeSets count minutes
                    |> Labels.choose options
                    |> List.map2 (\plotPx ( _, labels ) -> not (List.isEmpty labels) && apart plotPx labels) Labels.buckets
                    |> List.all identity
                    |> Expect.equal True
        , test "a time axis takes a coarser step of the clock on a narrow plot" <|
            \_ ->
                -- an hour that ends at 12:31
                timeSets 61 1
                    |> Labels.choose options
                    |> Expect.all
                        [ textsAt 11 >> List.length >> Expect.equal 12
                        , textsAt 4 >> Expect.equal [ "11:45", "12:00", "12:15", "12:30" ]
                        ]
        , test "two weeks of days name every second day, not only the Mondays" <|
            \_ ->
                TimeAxis.tickSets Locale.en 12 (List.map (\i -> Date.fromEpochDay (20727 + i)) (List.range 0 13))
                    |> List.head
                    |> Maybe.map List.length
                    |> Expect.equal (Just 7)
        , test "five categories go on two lines before one is left out" <|
            \_ ->
                Labels.choose { options | slots = Just 5 } (categories ages)
                    |> Expect.all
                        [ List.drop 5 >> List.head >> Maybe.map (Tuple.mapSecond (List.map .text)) >> Expect.equal (Just ( True, ages ))
                        , List.drop 9 >> List.head >> Maybe.map Tuple.first >> Expect.equal (Just False)
                        , textsAt 9 >> Expect.equal ages
                        ]
        , test "a text wraps at its spaces, a word wider than its slot does not fit" <|
            \_ ->
                Expect.equal ( True, False )
                    ( Labels.wrapsInTwo 60 [ "Over 90 days" ], Labels.wrapsInTwo 60 [ "Administration" ] )
        , test "a thinned value axis keeps zero" <|
            \_ ->
                Labels.thinTicks (\v -> v == 0) [ -30, -20, -10, 0, 10, 20 ]
                    |> List.take 3
                    |> Expect.equal [ [ -30, -20, -10, 0, 10, 20 ], [ -20, 0, 20 ], [ -30, 0 ] ]
        ]
