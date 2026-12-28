module ChartTimeAxisCoreTest exposing (suite)

import Expect
import Klar.Chart.TimeAxis as TimeAxis
import Klar.Date as Date exposing (Date)
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


daily : Int -> Date -> List Date
daily n start =
    List.range 0 (n - 1) |> List.map (\i -> Date.addDays i start)


suite : Test
suite =
    describe "Chart.TimeAxis"
        [ test "7 daily dates give day ticks" <|
            \_ ->
                let
                    found =
                        TimeAxis.ticks Locale.en 8 (daily 7 (date 2026 10 5))
                in
                Expect.equal ( 7, TimeAxis.Day, "5 Oct" )
                    ( List.length found
                    , TimeAxis.unitOf 8 (daily 7 (date 2026 10 5))
                    , found |> List.head |> Maybe.map .label |> Maybe.withDefault ""
                    )
        , test "400 days give month ticks, January is major" <|
            \_ ->
                let
                    dates =
                        daily 400 (date 2027 1 1)

                    found =
                        TimeAxis.ticks Locale.en 16 dates
                in
                Expect.equal ( TimeAxis.Month, [ "2027", "2028" ], True )
                    ( TimeAxis.unitOf 16 dates
                    , found |> List.filter .major |> List.map .label
                    , List.all (\t -> Date.day t.date == 1) found
                    )
        , test "5 years give year ticks" <|
            \_ ->
                let
                    dates =
                        [ date 2022 3 15, date 2027 3 15 ]
                in
                Expect.equal ( TimeAxis.Year, [ "2023", "2024", "2025", "2026", "2027" ] )
                    ( TimeAxis.unitOf 8 dates
                    , TimeAxis.ticks Locale.en 8 dates |> List.map .label
                    )
        , test "a single date gives one tick in the middle" <|
            \_ ->
                Expect.equal [ 0.5 ]
                    (TimeAxis.ticks Locale.en 6 [ date 2026 10 5 ] |> List.map .position)
        , test "unsorted input is sorted with an index map" <|
            \_ ->
                let
                    l =
                        TimeAxis.layout [ date 2026 10 3, date 2026 10 1, date 2026 10 2 ]
                in
                Expect.equal ( [ 1, 2, 0 ], [ 2, 0, 1 ], [ 0, 0.5, 1 ] )
                    ( l.order, l.rank, l.positions )
        , test "evenly spaced dates are detected" <|
            \_ ->
                Expect.equal ( True, False )
                    ( (TimeAxis.layout (daily 6 (date 2026 10 1))).even
                    , (TimeAxis.layout [ date 2026 10 1, date 2026 10 2, date 2026 10 5 ]).even
                    )
        , test "a 3-day hole in daily data is a gap" <|
            \_ ->
                let
                    dates =
                        [ date 2026 10 1, date 2026 10 2, date 2026 10 3, date 2026 10 7, date 2026 10 8 ]

                    l =
                        TimeAxis.layout dates
                in
                Expect.equal ( [ ( 2, 3 ) ], False )
                    ( l.gaps, l.even )
        , test "a single date or evenly spaced data has no gap" <|
            \_ ->
                Expect.equal ( [], [], [ 0.5 ] )
                    ( (TimeAxis.layout [ date 2026 1 1 ]).gaps
                    , (TimeAxis.layout (daily 5 (date 2026 1 1))).gaps
                    , (TimeAxis.layout [ date 2026 1 1 ]).positions
                    )
        , test "Feb 29 2028 is a real day on the axis" <|
            \_ ->
                let
                    dates =
                        [ date 2028 2 27, date 2028 3 2 ]

                    l =
                        TimeAxis.layout dates

                    found =
                        TimeAxis.ticks Locale.en 8 dates
                in
                Expect.equal ( [ 0, 4 ], [ "27 Feb", "28 Feb", "29 Feb", "1 Mar", "2 Mar" ] )
                    ( List.map (\d -> d - (List.head l.days |> Maybe.withDefault 0)) l.days
                    , List.map .label found
                    )
        , test "tick count never exceeds wanted and ticks stay in the span" <|
            \_ ->
                let
                    spans =
                        [ daily 3 (date 2026 1 1), daily 90 (date 2026 1 1), daily 400 (date 2026 1 1), daily 4000 (date 2000 1 1) ]

                    ok wanted dates =
                        let
                            found =
                                TimeAxis.ticks Locale.en wanted dates
                        in
                        List.length found <= wanted && List.all (\t -> t.position >= 0 && t.position <= 1) found
                in
                Expect.equal True
                    (List.all (\w -> List.all (ok w) spans) [ 1, 2, 3, 5, 8, 12 ])
        , test "labels follow the locale" <|
            \_ ->
                let
                    dates =
                        daily 3 (date 2026 5 1)

                    labels locale =
                        TimeAxis.ticks locale 8 dates |> List.map .label

                    months locale =
                        TimeAxis.ticks locale 6 (daily 100 (date 2026 1 1)) |> List.map .label
                in
                Expect.equal ( ( [ "1 May", "2 May", "3 May" ], [ "1. mai", "2. mai", "3. mai" ] ), ( [ "2026", "Feb", "Mar", "Apr" ], [ "2026", "feb", "mar", "apr" ] ) )
                    ( ( labels Locale.en, labels Locale.nb ), ( months Locale.en, months Locale.nb ) )
        ]
