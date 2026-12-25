module ShiftsTest exposing (suite)

import Api.OnCall exposing (Override, Shifts, Span)
import Expect
import Klar.Date as Date
import Klar.TimeGrid as TimeGrid
import Shifts
import Test exposing (Test, describe, test)
import Time


{-| Oslo in autumn 2026: UTC+2 until 01:00 UTC on 25 October, then UTC+1 (minute 29881500).
-}
oslo : Time.Zone
oslo =
    Time.customZone 60 [ { start = 29881500 - 1, offset = 60 }, { start = 29579100 - 1, offset = 120 } ]


at : Int -> Time.Posix
at =
    Time.millisToPosix


hour : Int
hour =
    3600000


{-| Monday 19 October 2026 07:00 UTC is 09:00 in Oslo.
-}
monday19 : Int
monday19 =
    1792393200000


date : Int -> Int -> Int -> Date.Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


suite : Test
suite =
    describe "Shifts"
        [ test "a week over 25 October is a morning, six whole days and a morning" <|
            \_ ->
                -- Monday 26 October 09:00 in Oslo is 08:00 UTC: the week is 169 hours long
                Shifts.pieces oslo { start = at monday19, end = at (monday19 + 169 * hour) }
                    |> Expect.equal
                        [ TimeGrid.Timed { start = at monday19, end = at (monday19 + 15 * hour) }
                        , TimeGrid.AllDay { from = date 2026 10 20, to = date 2026 10 25 }
                        , TimeGrid.Timed { start = at (monday19 + 160 * hour), end = at (monday19 + 169 * hour) }
                        ]
        , test "midnight of 26 October is 23:00 UTC, after the 25-hour day" <|
            \_ ->
                Date.toPosix oslo (date 2026 10 26)
                    |> Expect.equal (at (monday19 + 160 * hour))
        , test "a shift inside one day is one timed piece" <|
            \_ ->
                Shifts.pieces oslo { start = at monday19, end = at (monday19 + 8 * hour) }
                    |> Expect.equal [ TimeGrid.Timed { start = at monday19, end = at (monday19 + 8 * hour) } ]
        , test "a shift that ends at midnight is one timed piece" <|
            \_ ->
                Shifts.pieces oslo { start = at monday19, end = at (monday19 + 15 * hour) }
                    |> Expect.equal [ TimeGrid.Timed { start = at monday19, end = at (monday19 + 15 * hour) } ]
        , test "an empty span has no pieces" <|
            \_ ->
                Shifts.pieces oslo { start = at monday19, end = at monday19 } |> Expect.equal []
        , test "layer events are locked and an override is one event" <|
            \_ ->
                Shifts.toEvents oslo { gapTitle = "Nobody", overrideDetail = "Override", saving = Nothing } { week | final = [], gaps = [] }
                    |> List.length
                    |> Expect.equal 4
        , test "an event leads back to its record: any piece to the whole shift, a final shift of an override to the override" <|
            \_ ->
                let
                    start plus =
                        String.fromInt (monday19 + plus * hour)
                in
                List.map (\id -> Shifts.entry id week)
                    [ "l1-" ++ start 0 ++ "-2", "o-7", "f-" ++ start 105 ++ "-0", "f-" ++ start 0 ++ "-1", "g-" ++ start 120 ++ "-0", "o-8", "l2-" ++ start 0 ++ "-0" ]
                    |> Expect.equal
                        [ Just (Shifts.ShiftEntry shift)
                        , Just (Shifts.OverrideEntry override)
                        , Just (Shifts.OverrideEntry override)
                        , Just (Shifts.ShiftEntry { shift | endsAt = at (monday19 + 105 * hour) })
                        , Just (Shifts.GapEntry { startsAt = at (monday19 + 120 * hour), endsAt = at (monday19 + 169 * hour) })
                        , Nothing
                        , Nothing
                        ]
        ]


shift : Span
shift =
    { startsAt = at monday19, endsAt = at (monday19 + 169 * hour), user = Just { id = 1, name = "Aisha Rahman" }, layerName = "Weekly", overrideId = Nothing }


override : Override
override =
    { id = 7, user = Just { id = 2, name = "Jonas Økland" }, startsAt = at (monday19 + 105 * hour), endsAt = at (monday19 + 120 * hour), reason = "", createdBy = Nothing, version = 1 }


week : Shifts
week =
    { from = at monday19
    , to = at (monday19 + 169 * hour)
    , layers = [ { id = 1, name = "Weekly", shifts = [ shift ] } ]
    , overrides = [ override ]
    , final =
        [ { shift | endsAt = override.startsAt }
        , { shift | startsAt = override.startsAt, endsAt = override.endsAt, user = override.user, overrideId = Just 7 }
        ]
    , gaps = [ { startsAt = override.endsAt, endsAt = at (monday19 + 169 * hour) } ]
    }
