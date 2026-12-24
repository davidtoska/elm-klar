module ProposalTest exposing (suite)

{-| The arithmetic of "Find a time": what a proposed time means for each person, and where it
goes after a gesture or on another day.
-}

import Api.Schedule exposing (Person, Status(..))
import Event.Proposal as Proposal
import Expect
import Klar.Date as Date exposing (Date)
import Klar.Theme as Theme
import Test exposing (Test, describe, test)
import Time
import Zone


day : Int -> Date
day d =
    Date.fromParts 2027 3 d |> Maybe.withDefault (Date.fromEpochDay 0)


{-| Oslo in the spring of 2027: summer time from 28 March, 01:00 UTC.
-}
oslo : Time.Zone
oslo =
    Time.customZone 60 [ { start = Date.toEpochDay (day 28) * 1440 + 59, offset = 120 } ]


at : Int -> Int -> Time.Posix
at d minute =
    Zone.wallToPosix oslo (Date.toEpochDay (day d) * 1440 + minute)


window : Int -> Int -> Int -> { start : Time.Posix, end : Time.Posix }
window d from to =
    { start = at d from, end = at d to }


ms : Int -> Int -> Int
ms d minute =
    Time.posixToMillis (at d minute)


person : Person
person =
    { id = "maya@example.test"
    , name = "Maya"
    , me = False
    , status = Free
    , zone = "America/New_York"
    , localStart = ""
    , localEnd = ""
    , isRoom = False
    , capacity = 0
    , busy = [ { startMs = ms 10 960, endMs = ms 10 1020, allDay = False, kind = Busy, title = Nothing } ]
    , working = [ { startMs = ms 10 900, endMs = ms 10 1380 } ]
    , holiday = False
    }


suite : Test
suite =
    describe "Find a time"
        [ test "a time inside the working day is free, a taken or an early one is not" <|
            \_ ->
                List.map (\( from, to ) -> Proposal.standing (window 10 from to) person) [ ( 900, 945 ), ( 945, 975 ), ( 600, 660 ), ( 1020, 1065 ) ]
                    |> Expect.equal [ Free, Busy, OutsideHours, Free ]
        , test "my own focus time gives way, that of others does not" <|
            \_ ->
                let
                    focused me =
                        { person | me = me, busy = [ { startMs = ms 10 900, endMs = ms 10 1020, allDay = False, kind = Focus, title = Nothing } ] }
                in
                List.map (focused >> Proposal.standing (window 10 900 930)) [ True, False ]
                    |> Expect.equal [ Tentative, Focus ]
        , test "a day off work for everybody is a holiday, not odd hours" <|
            \_ -> Proposal.standing (window 10 900 930) { person | working = [], holiday = True } |> Expect.equal Holiday
        , test "a room has no working hours, only bookings" <|
            \_ ->
                List.map (\( from, to ) -> Proposal.standing (window 10 from to) { person | isRoom = True, working = [] }) [ ( 420, 450 ), ( 960, 990 ) ]
                    |> Expect.equal [ Free, Busy ]
        , test "the column is red where the person cannot, green where they can" <|
            \_ ->
                List.map Proposal.toneOf [ Free, Busy, OutsideHours, OutOfOffice, Tentative ]
                    |> Expect.equal [ Theme.Success, Theme.Danger, Theme.Danger, Theme.Danger, Theme.Warning ]
        , test "seven people and one room have a column; a person without a calendar has none" <|
            \_ ->
                let
                    many =
                        { person | id = "none", status = NoCalendar } :: List.map (\n -> { person | id = "p" ++ String.fromInt n }) (List.range 1 9) ++ [ { person | id = "room", isRoom = True } ]
                in
                Proposal.columns (window 10 900 930) many
                    |> List.map (.person >> .id)
                    |> Expect.equal [ "p1", "p2", "p3", "p4", "p5", "p6", "p7", "room" ]
        , test "working hours are minutes of the reader's day" <|
            \_ ->
                Proposal.workingMinutes oslo (day 10) { person | working = [ { startMs = ms 10 900, endMs = ms 11 60 } ] }
                    |> Expect.equal [ { from = 900, to = 1440 } ]
        , test "a dragged column gives its time; a press on an empty slot keeps the length" <|
            \_ ->
                [ Proposal.movedTo (window 10 600 645) (Just "proposal-x") (window 10 900 1000)
                , Proposal.movedTo (window 10 600 645) Nothing (window 10 900 930)
                ]
                    |> Expect.equal [ window 10 900 1000, window 10 900 945 ]
        , test "another day keeps the clock across the change to summer time" <|
            \_ ->
                Proposal.onDay oslo (day 29) (window 26 900 945) |> Expect.equal (window 29 900 945)
        , test "the fourteen days stay while the proposal is inside them, and never start in the past" <|
            \_ ->
                [ Proposal.windowStart (day 1) (day 10) Nothing
                , Proposal.windowStart (day 1) (day 23) (Just (day 10))
                , Proposal.windowStart (day 1) (day 24) (Just (day 10))
                , Proposal.windowStart (day 12) (day 10) Nothing
                ]
                    |> Expect.equal [ day 10, day 10, day 24, day 12 ]
        ]
