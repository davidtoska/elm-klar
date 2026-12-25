module Api.Cover exposing
    ( Absence
    , Answer
    , Free
    , Lesson
    , Teacher
    , answerDecoder
    , savedDecoder
    , teachersDecoder
    )

{-| Cover planning (S27): `GET /api/cover?date`, the teachers for the absence form
(`GET /api/timetable/teachers`) and the answer of a saved absence. No transport here.
-}

import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)


type alias Absence =
    { id : Int, version : Int, staffId : Int, name : String, from : String, to : String, reason : String, lessons : Int }


type alias Free =
    { id : Int, name : String, sameDepartment : Bool, load : Int, max : Int, full : Bool }


type alias Lesson =
    { id : Int
    , version : Int
    , section : String
    , period : Int
    , length : Int
    , startsMin : Int
    , endsMin : Int
    , room : String
    , teacher : String
    , substitute : String
    , covered : Bool
    , free : List Free
    }


type alias Answer =
    { date : String, absent : List Absence, lessons : List Lesson, uncovered : Int }


type alias Teacher =
    { id : Int, name : String }


answerDecoder : Decoder Answer
answerDecoder =
    Decode.map4 Answer
        (Decode.field "date" Decode.string)
        (Decode.field "absent" (Decode.list absenceDecoder))
        (Decode.field "lessons" (Decode.list lessonDecoder))
        (Decode.field "uncovered" Decode.int)


absenceDecoder : Decoder Absence
absenceDecoder =
    Decode.succeed Absence
        |> req "id" Decode.int
        |> req "version" Decode.int
        |> req "staffId" Decode.int
        |> req "name" Decode.string
        |> req "from" Decode.string
        |> req "to" Decode.string
        |> req "reason" Decode.string
        |> req "lessons" Decode.int


lessonDecoder : Decoder Lesson
lessonDecoder =
    Decode.succeed Lesson
        |> req "lessonId" Decode.int
        |> req "version" Decode.int
        |> req "section" Decode.string
        |> req "period" Decode.int
        |> req "length" Decode.int
        |> req "startsMin" Decode.int
        |> req "endsMin" Decode.int
        |> req "room" Decode.string
        |> req "teacher" Decode.string
        |> req "substitute" Decode.string
        |> req "covered" Decode.bool
        |> req "free" (Decode.list freeDecoder)


freeDecoder : Decoder Free
freeDecoder =
    Decode.succeed Free
        |> req "id" Decode.int
        |> req "name" Decode.string
        |> req "sameDepartment" (Decode.oneOf [ Decode.bool, Decode.map (\n -> n /= 0) Decode.int ])
        |> req "load" Decode.int
        |> req "max" (Decode.oneOf [ Decode.int, Decode.succeed 0 ])
        |> req "full" Decode.bool


teachersDecoder : Decoder (List Teacher)
teachersDecoder =
    Decode.list (Decode.map2 Teacher (Decode.field "id" Decode.int) (Decode.field "name" Decode.string))


savedDecoder : Decoder Int
savedDecoder =
    Decode.field "id" Decode.int
