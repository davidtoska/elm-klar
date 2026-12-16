module Api.StudentAttendance exposing
    ( Attendance
    , Counts
    , CourseAbsence
    , Day
    , WeekMark
    , decoder
    )

{-| The answer of `GET /api/students/{id}/attendance` (S13): a dot per day, one week's marks by
period, counts per status and undocumented absence per course against the limit. No transport here.
-}

import Api.Attendance as Attendance exposing (Status)
import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)


type alias Day =
    { date : String, marks : Int, absent : Int, late : Int, excused : Int }


type alias WeekMark =
    { date : String
    , period : Int
    , section : String
    , course : String
    , status : Status
    , minutesLate : Maybe Int
    , note : String
    }


type alias CourseAbsence =
    { sectionId : Int
    , section : String
    , course : String
    , marks : Int
    , absent : Int
    , shareBp : Int
    , overLimit : Bool
    , warning : Bool
    }


type alias Counts =
    { present : Int, absent : Int, late : Int, excused : Int, activity : Int }


type alias Attendance =
    { from : String
    , to : String
    , today : String
    , days : List Day
    , counts : Counts
    , weekFrom : String
    , weekTo : String
    , week : List WeekMark
    , courses : List CourseAbsence
    , limitBp : Int
    , limitFromYear : Int
    , yearLevel : Int
    }


dayDecoder : Decoder Day
dayDecoder =
    Decode.map5 Day
        (Decode.field "date" Decode.string)
        (Decode.field "marks" Decode.int)
        (Decode.field "absent" Decode.int)
        (Decode.field "late" Decode.int)
        (Decode.field "excused" Decode.int)


weekMarkDecoder : Decoder WeekMark
weekMarkDecoder =
    Decode.succeed WeekMark
        |> req "date" Decode.string
        |> req "period" Decode.int
        |> req "section" Decode.string
        |> req "course" Decode.string
        |> req "status" (Decode.map Attendance.statusFromString Decode.string)
        |> req "minutesLate" (Decode.nullable Decode.int)
        |> req "note" Decode.string


courseDecoder : Decoder CourseAbsence
courseDecoder =
    Decode.succeed CourseAbsence
        |> req "sectionId" Decode.int
        |> req "section" Decode.string
        |> req "course" Decode.string
        |> req "marks" Decode.int
        |> req "absent" Decode.int
        |> req "shareBp" Decode.int
        |> req "overLimit" Decode.bool
        |> req "warning" Decode.bool


countsDecoder : Decoder Counts
countsDecoder =
    Decode.map5 Counts
        (Decode.field "present" Decode.int)
        (Decode.field "absent" Decode.int)
        (Decode.field "late" Decode.int)
        (Decode.field "excused" Decode.int)
        (Decode.field "activity" Decode.int)


decoder : Decoder Attendance
decoder =
    Decode.succeed Attendance
        |> req "from" Decode.string
        |> req "to" Decode.string
        |> req "today" Decode.string
        |> req "days" (Decode.list dayDecoder)
        |> req "counts" countsDecoder
        |> Decode.map2 (|>) (Decode.at [ "week", "from" ] Decode.string)
        |> Decode.map2 (|>) (Decode.at [ "week", "to" ] Decode.string)
        |> Decode.map2 (|>) (Decode.at [ "week", "marks" ] (Decode.list weekMarkDecoder))
        |> req "courses" (Decode.list courseDecoder)
        |> req "limitBp" Decode.int
        |> req "limitFromYear" Decode.int
        |> req "yearLevel" Decode.int
