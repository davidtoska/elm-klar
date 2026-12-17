module ZoneTest exposing (suite)

{-| The zone with its changes of the clock, and the occurrences as events of the
grid: a stand-up at 09:00 stays at 09:00 on both sides of the spring change.
-}

import Expect
import Gcal exposing (EventTime(..))
import Json.Decode as Decode
import Klar.Date as Date exposing (Date)
import Klar.TimeGrid as TimeGrid
import Occurrence
import Test exposing (Test, describe, test)
import Time
import Zone


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


{-| Oslo around the spring of 2027: +01:00, then +02:00 from 28 March 01:00 UTC
(an era of `Time.customZone` applies from the minute after its `start`).
-}
oslo : Time.Zone
oslo =
    Time.customZone 60 [ { start = Date.toEpochDay (date 2027 3 28) * 1440 + 59, offset = 120 } ]


wall : Date -> Int -> Int
wall d minute =
    Date.toEpochDay d * 1440 + minute


minutesOf : Time.Posix -> Int
minutesOf posix =
    Time.posixToMillis posix // 60000


calendar : Gcal.CalendarEntry
calendar =
    { id = "c"
    , summary = "C"
    , description = ""
    , timeZone = "Europe/Oslo"
    , backgroundColor = "#4986e7"
    , foregroundColor = "#000000"
    , accessRole = Gcal.Owner
    , primary = True
    , selected = True
    }


standUp : Gcal.Event
standUp =
    let
        e =
            Gcal.emptyEvent
                (Timed { date = date 2027 3 22, minute = 540, offset = "", timeZone = "Europe/Oslo" })
                (Timed { date = date 2027 3 22, minute = 555, offset = "", timeZone = "Europe/Oslo" })
    in
    { e | id = "standup", summary = "Stand-up", recurrence = [ "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR" ] }


suite : Test
suite =
    describe "Zone and the grid"
        [ test "the answer of api/zones decodes to a zone with its eras" <|
            \_ ->
                Decode.decodeString Zone.decoder """{"name":"Europe/Oslo","default":60,"eras":[{"start":28883580,"offset":120}]}"""
                    |> Result.map (\z -> ( Zone.offsetAt z (Time.millisToPosix 0), Zone.offsetAt z (Time.millisToPosix (28883580 * 60000)) ))
                    |> Expect.equal (Ok ( 60, 120 ))
        , test "a wall time before and after the change is the right moment" <|
            \_ ->
                ( minutesOf (Zone.wallToPosix oslo (wall (date 2027 3 26) 540)), minutesOf (Zone.wallToPosix oslo (wall (date 2027 3 29) 540)) )
                    |> Expect.equal ( wall (date 2027 3 26) 480, wall (date 2027 3 29) 420 )
        , test "wall time and moment go both ways" <|
            \_ ->
                [ wall (date 2027 3 1) 0, wall (date 2027 3 28) 180, wall (date 2027 10 31) 600 ]
                    |> List.map (\w -> Zone.posixToWall oslo (Zone.wallToPosix oslo w) - w)
                    |> Expect.equal [ 0, 0, 0 ]
        , test "the skipped hour of the spring change lands after it" <|
            \_ ->
                -- 02:30 on 28 March does not exist in Oslo: it is read as 03:30.
                Zone.posixToWall oslo (Zone.wallToPosix oslo (wall (date 2027 3 28) 150))
                    |> Expect.equal (wall (date 2027 3 28) 210)
        , test "the stand-up starts at 09:00 on the grid every day of both weeks" <|
            \_ ->
                Occurrence.expand { from = date 2027 3 22, to = date 2027 4 3 } calendar standUp
                    |> List.map (Occurrence.whenOf oslo)
                    |> List.map
                        (\w ->
                            case w of
                                TimeGrid.Timed t ->
                                    ( Time.toHour oslo t.start, Time.toMinute oslo t.end )

                                TimeGrid.AllDay _ ->
                                    ( -1, -1 )
                        )
                    |> Expect.equal (List.repeat 10 ( 9, 15 ))
        , test "an all-day event gives its last day, not the exclusive end" <|
            \_ ->
                let
                    e =
                        Gcal.emptyEvent (AllDay (date 2027 3 22)) (AllDay (date 2027 3 25))
                in
                Occurrence.expand { from = date 2027 3 22, to = date 2027 3 29 } calendar { e | id = "trip" }
                    |> List.map (Occurrence.whenOf oslo)
                    |> Expect.equal [ TimeGrid.AllDay { from = date 2027 3 22, to = date 2027 3 24 } ]
        , test "an event of a calendar one may only read is locked; a recurring one is not (N10)" <|
            \_ ->
                let
                    single =
                        { standUp | id = "single", recurrence = [] }

                    first =
                        List.head >> Maybe.map Occurrence.isLocked
                in
                ( first (Occurrence.expand { from = date 2027 3 22, to = date 2027 3 23 } calendar standUp)
                , first (Occurrence.expand { from = date 2027 3 22, to = date 2027 3 23 } calendar single)
                , first (Occurrence.expand { from = date 2027 3 22, to = date 2027 3 23 } { calendar | accessRole = Gcal.Reader } single)
                )
                    |> Expect.equal ( Just False, Just False, Just True )
        ]
