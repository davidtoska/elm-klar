module Api.Timetable exposing
    ( CalendarAnswer
    , CalendarEvent
    , Clash
    , ClashReport
    , Kept
    , Lesson
    , Meeting
    , Period
    , Person
    , SeriesAnswer
    , Suggestion
    , TeacherLoad
    , Unscheduled
    , Verdict
    , VerdictClash
    , calendarDecoder
    , clashReportDecoder
    , lessonDecoder
    , lessonsDecoder
    , meetingDecoder
    , peopleDecoder
    , periodsDecoder
    , seriesDecoder
    , verdictDecoder
    )

{-| The types and decoders of the timetable (S8): dated lessons, the term calendar and the
bell schedule. Dates are `YYYY-MM-DD` and times of day are minutes from midnight in school
time; `Timetable` turns them into moments. No transport here.
-}

import Api.Json exposing (maybeInt, maybeString, req)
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
    , version : Int
    , meetingId : Maybe Int
    , meetingVersion : Int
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
        |> req "version" Decode.int
        |> Decode.andThen (\partial -> Decode.map partial (maybeInt "meetingId"))
        |> req "meetingVersion" Decode.int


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


{-| A teacher for the week view's picker.
-}
type alias Person =
    { id : Int, name : String }


peopleDecoder : Decoder (List Person)
peopleDecoder =
    Decode.list
        (Decode.succeed Person
            |> req "id" Decode.int
            |> req "name" Decode.string
        )


{-| One thing the term's timetable breaks (5.2): `kind` is room, teacher, students, capacity or
roomType; `roomId`, `staffId` and `count` are given for the kinds they belong to; `date`, `building` and
`roomPage` say where to look at it (the first lesson of the clash from today on).
-}
type alias Clash =
    { kind : String
    , message : String
    , sectionIds : List Int
    , roomId : Maybe Int
    , staffId : Maybe Int
    , count : Maybe Int
    , date : Maybe String
    , building : Maybe String
    , roomPage : Maybe Int
    }


type alias Unscheduled =
    { id : Int, name : String, block : String, enrolled : Int }


type alias TeacherLoad =
    { staffId : Int, name : String, lessons : Int, max : Int }


type alias ClashReport =
    { clashes : List Clash
    , unscheduled : List Unscheduled
    , load : List TeacherLoad
    , overloaded : Int
    }


clashReportDecoder : Decoder ClashReport
clashReportDecoder =
    Decode.map4 ClashReport
        (Decode.field "clashes"
            (Decode.list
                (Decode.succeed Clash
                    |> req "kind" Decode.string
                    |> req "message" Decode.string
                    |> req "sectionIds" (Decode.list Decode.int)
                    |> Decode.andThen (\partial -> Decode.map partial (maybeInt "roomId"))
                    |> Decode.andThen (\partial -> Decode.map partial (maybeInt "staffId"))
                    |> Decode.andThen (\partial -> Decode.map partial (maybeInt "count"))
                    |> Decode.andThen (\partial -> Decode.map partial (maybeString "date"))
                    |> Decode.andThen (\partial -> Decode.map partial (maybeString "building"))
                    |> Decode.andThen (\partial -> Decode.map partial (maybeInt "roomPage"))
                )
            )
        )
        (Decode.field "unscheduled"
            (Decode.list
                (Decode.succeed Unscheduled
                    |> req "id" Decode.int
                    |> req "name" Decode.string
                    |> req "block" Decode.string
                    |> req "enrolled" Decode.int
                )
            )
        )
        (Decode.field "load"
            (Decode.list
                (Decode.succeed TeacherLoad
                    |> req "staffId" Decode.int
                    |> req "name" Decode.string
                    |> req "lessons" Decode.int
                    |> req "max" Decode.int
                )
            )
        )
        (Decode.field "overloaded" Decode.int)


{-| One clash of a change that has not been made; soft ones need an override reason.
-}
type alias VerdictClash =
    { kind : String, message : String, soft : Bool }


{-| A slot the lesson could take, with no hard clash.
-}
type alias Suggestion =
    { date : String, period : Int, startsMin : Int, roomId : Int, room : String }


{-| The answer of the check.
-}
type alias Verdict =
    { clashes : List VerdictClash, suggestions : List Suggestion, overridable : Bool }


verdictDecoder : Decoder Verdict
verdictDecoder =
    Decode.map3 Verdict
        (Decode.field "clashes"
            (Decode.list
                (Decode.map3 VerdictClash
                    (Decode.field "kind" Decode.string)
                    (Decode.field "message" Decode.string)
                    (Decode.oneOf [ Decode.field "soft" Decode.bool, Decode.succeed False ])
                )
            )
        )
        (Decode.field "suggestions"
            (Decode.list
                (Decode.succeed Suggestion
                    |> req "date" Decode.string
                    |> req "period" Decode.int
                    |> req "startsMin" Decode.int
                    |> req "roomId" Decode.int
                    |> req "room" Decode.string
                )
            )
        )
        (Decode.field "overridable" Decode.bool)


{-| A lesson a series change left alone, and why (moved, cancelled, substituted, register taken).
-}
type alias Kept =
    { lessonId : Int, date : String, reason : String }


type alias SeriesAnswer =
    { kept : List Kept, generated : Int, removed : Int }


seriesDecoder : Decoder SeriesAnswer
seriesDecoder =
    Decode.map3 SeriesAnswer
        (Decode.field "kept"
            (Decode.list
                (Decode.map3 Kept
                    (Decode.field "lessonId" Decode.int)
                    (Decode.field "date" Decode.string)
                    (Decode.field "reason" Decode.string)
                )
            )
        )
        (Decode.field "generated" Decode.int)
        (Decode.field "removed" Decode.int)
