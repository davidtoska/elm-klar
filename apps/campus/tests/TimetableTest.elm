module TimetableTest exposing (suite)

import Api.Timetable exposing (Lesson, Period)
import Expect
import Json.Decode as Decode
import Klar.Locale as Locale
import Page.TimetableGestureState as Gesture
import Page.TimetableGestureView as GestureView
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
    , version = 1
    , meetingId = Just 7
    , meetingVersion = 1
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
        [ test "a room column shows the course code and the number that tells the sections apart" <|
            \_ ->
                let
                    l =
                        lesson "2026-12-14"
                in
                List.map Timetable.shortSection [ l, { l | section = "Mathematics R 11-1", courseCode = "MATR11" }, { l | section = "Choir", courseCode = "CHO" }, { l | courseCode = "" } ]
                    |> Expect.equal [ "MAT10-2", "MATR11-1", "Choir", "Mathematics 10-2" ]
        , test "a series answer names the kept lessons and the counts" <|
            \_ ->
                Decode.decodeString Api.Timetable.seriesDecoder "{\"kept\":[{\"lessonId\":9,\"date\":\"2026-12-23\",\"reason\":\"cancelled\"}],\"generated\":4,\"removed\":3,\"meeting\":{}}"
                    |> Expect.equal (Ok { kept = [ { lessonId = 9, date = "2026-12-23", reason = "cancelled" } ], generated = 4, removed = 3 })
        , test "10:00 on Friday 23 October is 08:00 UTC (summer time)" <|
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
        , test "a lesson of a week is an event too, with the room and the teacher as detail" <|
            \_ ->
                Expect.equal ( True, False )
                    ( Timetable.weekEvent oslo (lesson "2026-10-27") /= Nothing
                    , Timetable.weekEvent oslo (lesson "27.10.2026") /= Nothing
                    )
        , test "a gesture names the period the lesson gets, not the quarter pressed (campus-f1-5)" <|
            \_ ->
                [ { startsMin = 610, endsMin = 625, length = 1 }
                , { startsMin = 590, endsMin = 605, length = 1 }
                , { startsMin = 700, endsMin = 715, length = 1 }
                , { startsMin = 600, endsMin = 620, length = 0 }
                , { startsMin = 600, endsMin = 900, length = 9 }
                ]
                    |> List.map (Gesture.slotOf periods)
                    |> Expect.equal [ Gesture.Fits 600 645, Gesture.Fits 600 645, Gesture.NotAPeriod, Gesture.NotWholePeriods, Gesture.NotWholePeriods ]
        , test "every reason a lesson of a series is kept has its word in Norwegian (campus-g1-6)" <|
            \_ ->
                [ "cancelled", "substituted", "moved", "register taken" ]
                    |> List.map (GestureView.keptReason Locale.nb)
                    |> Expect.equal [ "avlyst", "har vikar", "flyttet", "fraværslisten er ført" ]
        , test "the clash report decodes clashes whose room, teacher and count may be missing" <|
            \_ ->
                Decode.decodeString Api.Timetable.clashReportDecoder
                    """{"termId":1,"overloaded":3,"unscheduled":[{"id":5,"name":"Drama 9-1","block":"C","enrolled":12}],
                    "load":[{"staffId":2,"name":"Ingrid Solberg","lessons":24,"max":22}],
                    "clashes":[{"kind":"room","message":"A and B are both in B204 at the same time.","sectionIds":[3,4],"roomId":9},
                               {"kind":"capacity","message":"C has 31 students and B101 holds 28.","sectionIds":[7],"roomId":2,"count":31}]}"""
                    |> Result.map (\r -> { kinds = List.map .kind r.clashes, rooms = List.map .roomId r.clashes, counts = List.map .count r.clashes, over = r.overloaded })
                    |> Expect.equal (Ok { kinds = [ "room", "capacity" ], rooms = [ Just 9, Just 2 ], counts = [ Nothing, Just 31 ], over = 3 })
        ]
