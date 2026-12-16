module TimetableTest exposing (suite)

import Api.Timetable exposing (Lesson, Period)
import Expect
import Test exposing (Test, describe, test)
import Time
import Timetable


{-| Oslo in 2026: UTC+2 from 29 March, UTC+1 again from 25 October (the clock changes at
01:00 UTC; an era applies from the minute after its start).
-}
oslo : Time.Zone
oslo =
    Time.customZone 60
        [ { start = 29881500 - 1, offset = 60 }
        , { start = 29579100 - 1, offset = 120 }
        ]


lesson : String -> Lesson
lesson date =
    { id = 1
    , sectionId = 2
    , section = "Mathematics 10-2"
    , courseCode = "MAT10"
    , courseTitle = "Mathematics"
    , date = date
    , period = 3
    , length = 1
    , startsMin = 600
    , endsMin = 645
    , roomId = Just 4
    , room = "B204"
    , building = "B"
    , teacher = "Ingrid Solberg"
    , substitute = ""
    , status = "scheduled"
    , cancelReason = ""
    , note = ""
    , registerStatus = "none"
    , enrolled = 6
    }


periods : List Period
periods =
    [ { id = 1, number = 1, startsMin = 495, endsMin = 540 }
    , { id = 2, number = 2, startsMin = 540, endsMin = 585 }
    , { id = 3, number = 3, startsMin = 600, endsMin = 645 }
    , { id = 4, number = 4, startsMin = 645, endsMin = 690 }
    , { id = 5, number = 5, startsMin = 720, endsMin = 765 }
    ]


number : Maybe Period -> Maybe Int
number =
    Maybe.map .number


suite : Test
suite =
    describe "Timetable"
        [ test "10:00 on Friday 23 October is 08:00 UTC (summer time)" <|
            \_ ->
                Timetable.moment oslo "2026-10-23" 600
                    |> Maybe.map (\at -> ( Time.toHour Time.utc at, Time.toMinute Time.utc at ))
                    |> Expect.equal (Just ( 8, 0 ))
        , test "10:00 on Monday 26 October is 09:00 UTC, after the clock changed" <|
            \_ ->
                Timetable.moment oslo "2026-10-26" 600
                    |> Maybe.map (\at -> ( Time.toHour Time.utc at, Time.toMinute Time.utc at ))
                    |> Expect.equal (Just ( 9, 0 ))
        , test "a lesson goes to a moment and back to its date and minutes on both sides of the change" <|
            \_ ->
                [ "2026-10-23", "2026-10-26", "2026-10-30", "2026-03-27", "2026-03-30" ]
                    |> List.map
                        (\date _ ->
                            Timetable.moment oslo date 645
                                |> Maybe.map (Timetable.parts oslo)
                                |> Expect.equal (Just { date = date, minutes = 645 })
                        )
                    |> (\checks -> Expect.all checks ())
        , test "a lesson of the week of 25 October is drawn as an event; a bad date has none" <|
            \_ ->
                Expect.equal ( True, False )
                    ( Timetable.event oslo (lesson "2026-10-27") /= Nothing
                    , Timetable.event oslo (lesson "27.10.2026") /= Nothing
                    )
        , test "a start inside a period is that period" <|
            \_ -> Expect.equal (Just 3) (number (Timetable.periodFor periods 610))
        , test "a start within the 15 minutes before a period snaps to it" <|
            \_ -> Expect.equal (Just 3) (number (Timetable.periodFor periods 590))
        , test "a start in the long break, more than 15 minutes before a period, is none" <|
            \_ -> Expect.equal Nothing (number (Timetable.periodFor periods 700))
        , test "a start 10 minutes before the first lesson after the long break snaps to it" <|
            \_ -> Expect.equal (Just 5) (number (Timetable.periodFor periods 710))
        , test "a start before the school day is none" <|
            \_ -> Expect.equal Nothing (number (Timetable.periodFor periods 400))
        , test "minutes of the day are written as hours and minutes" <|
            \_ -> Expect.equal [ "08:15", "10:00", "14:30" ] (List.map Timetable.clock [ 495, 600, 870 ])
        ]
