module Api.Timetable exposing
    ( CalendarAnswer
    , CalendarEvent
    , Lesson
    , Meeting
    , Period
    , calendarDecoder
    , lessonsDecoder
    , meetingDecoder
    , periodsDecoder
    )

{-| The types and decoders of the timetable (S8): dated lessons, the term calendar and the
bell schedule. Dates are `YYYY-MM-DD` and times of day are minutes from midnight in school
time; `Timetable` turns them into moments. No transport here.
-}

import Api.Json exposing (maybeInt, req)
import Json.Decode as Decode exposing (Decoder)


type alias Lesson =
    { id : Int
    , sectionId : Int
    , section : String
    , courseCode : String
    , courseTitle : String
    , date : String
    , period : Int
    , length : Int
    , startsMin : Int
    , endsMin : Int
    , roomId : Maybe Int
    , room : String
    , building : String
    , teacher : String
    , substitute : String
    , status : String
    , cancelReason : String
    , note : String
    , registerStatus : String
    , enrolled : Int
    }


type alias Period =
    { id : Int, number : Int, startsMin : Int, endsMin : Int }


type alias Meeting =
    { id : Int
    , weekday : Int
    , period : Int
    , length : Int
    , startsMin : Int
    , endsMin : Int
    , room : String
    , effectiveFrom : String
    , effectiveTo : String
    }


type alias CalendarEvent =
    { id : Int, title : String, kind : String, fromDate : String, toDate : String, noSchool : Bool }


type alias CalendarAnswer =
    { events : List CalendarEvent, noSchool : List String }


lessonDecoder : Decoder Lesson
lessonDecoder =
    Decode.succeed Lesson
        |> req "id" Decode.int
        |> req "sectionId" Decode.int
        |> req "section" Decode.string
        |> req "courseCode" Decode.string
        |> req "courseTitle" Decode.string
        |> req "date" Decode.string
        |> req "period" Decode.int
        |> req "length" Decode.int
        |> req "startsMin" Decode.int
        |> req "endsMin" Decode.int
        |> Decode.andThen (\partial -> Decode.map partial (maybeInt "roomId"))
        |> req "room" Decode.string
        |> req "building" Decode.string
        |> req "teacher" Decode.string
        |> req "substitute" Decode.string
        |> req "status" Decode.string
        |> req "cancelReason" Decode.string
        |> req "note" Decode.string
        |> req "registerStatus" Decode.string
        |> req "enrolled" Decode.int


lessonsDecoder : Decoder (List Lesson)
lessonsDecoder =
    Decode.field "lessons" (Decode.list lessonDecoder)


periodsDecoder : Decoder (List Period)
periodsDecoder =
    Decode.list
        (Decode.succeed Period
            |> req "id" Decode.int
            |> req "number" Decode.int
            |> req "startsMin" Decode.int
            |> req "endsMin" Decode.int
        )


meetingDecoder : Decoder Meeting
meetingDecoder =
    Decode.succeed Meeting
        |> req "id" Decode.int
        |> req "weekday" Decode.int
        |> req "period" Decode.int
        |> req "length" Decode.int
        |> req "startsMin" Decode.int
        |> req "endsMin" Decode.int
        |> req "room" Decode.string
        |> req "effectiveFrom" Decode.string
        |> req "effectiveTo" Decode.string


calendarDecoder : Decoder CalendarAnswer
calendarDecoder =
    Decode.map2 CalendarAnswer
        (Decode.field "events"
            (Decode.list
                (Decode.succeed CalendarEvent
                    |> req "id" Decode.int
                    |> req "title" Decode.string
                    |> req "kind" Decode.string
                    |> req "fromDate" Decode.string
                    |> req "toDate" Decode.string
                    |> req "noSchool" (Decode.map (\n -> n == 1) Decode.int)
                )
            )
        )
        (Decode.field "noSchool" (Decode.list Decode.string))
