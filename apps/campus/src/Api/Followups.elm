module Api.Followups exposing
    ( Absence
    , Contact
    , CourseShare
    , Detail
    , Followup
    , Note
    , Page
    , detailDecoder
    , followupDecoder
    , messageIdDecoder
    , noteIdDecoder
    , notesDecoder
    , pageDecoder
    )

{-| The absence follow-up queue (`GET /api/followups`), one follow-up with its figures (`GET
/api/followups/{id}`), the answer of an action and the notes of a student (`GET
/api/students/{id}/notes`), S26. No transport here.
-}

import Api.Json exposing (maybeInt, req)
import Json.Decode as Decode exposing (Decoder)
import Time


type alias Followup =
    { id : Int
    , version : Int
    , studentId : Int
    , student : String
    , number : String
    , group : String
    , sectionId : Maybe Int
    , section : String
    , reason : String
    , status : String
    , openedOn : String
    , note : String
    , assignedTo : String
    }


type alias Page =
    { items : List Followup, total : Int }


type alias CourseShare =
    { section : String, marks : Int, absent : Int, excused : Int, absentBp : Int }


type alias Absence =
    { date : String, section : String, status : String }


type alias Contact =
    { name : String, relation : String, email : String, phone : String, primary : Bool }


type alias Detail =
    { followup : Followup
    , limitBp : Int
    , warnBp : Int
    , rate : List ( String, Int )
    , courses : List CourseShare
    , absences : List Absence
    , contacts : List Contact
    }


type alias Note =
    { id : Int, at : Time.Posix, author : String, category : String, body : String, restricted : Bool }


followupDecoder : Decoder Followup
followupDecoder =
    Decode.succeed Followup
        |> req "id" Decode.int
        |> req "version" Decode.int
        |> req "studentId" Decode.int
        |> req "student" Decode.string
        |> req "number" Decode.string
        |> req "group" Decode.string
        |> Decode.map2 (|>) (maybeInt "sectionId")
        |> req "section" Decode.string
        |> req "reason" Decode.string
        |> req "status" Decode.string
        |> req "openedOn" Decode.string
        |> req "note" Decode.string
        |> req "assignedTo" Decode.string


pageDecoder : Decoder Page
pageDecoder =
    Decode.map2 Page
        (Decode.field "items" (Decode.list followupDecoder))
        (Decode.field "total" Decode.int)


detailDecoder : Decoder Detail
detailDecoder =
    Decode.succeed Detail
        |> req "followup" followupDecoder
        |> req "limitBp" Decode.int
        |> req "warnBp" Decode.int
        |> req "rate"
            (Decode.list
                (Decode.map2 Tuple.pair (Decode.field "date" Decode.string) (Decode.field "awayBp" Decode.int))
            )
        |> req "courses"
            (Decode.list
                (Decode.map5 CourseShare
                    (Decode.field "section" Decode.string)
                    (Decode.field "marks" Decode.int)
                    (Decode.field "absent" Decode.int)
                    (Decode.field "excused" Decode.int)
                    (Decode.field "absentBp" Decode.int)
                )
            )
        |> req "absences"
            (Decode.list
                (Decode.map3 Absence
                    (Decode.field "date" Decode.string)
                    (Decode.field "section" Decode.string)
                    (Decode.field "status" Decode.string)
                )
            )
        |> req "contacts"
            (Decode.list
                (Decode.map5 Contact
                    (Decode.field "name" Decode.string)
                    (Decode.field "relation" Decode.string)
                    (Decode.field "email" Decode.string)
                    (Decode.field "phone" Decode.string)
                    (Decode.field "primary" Decode.bool)
                )
            )


notesDecoder : Decoder (List Note)
notesDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.map6 Note
                (Decode.field "id" Decode.int)
                (Decode.field "at" Decode.int |> Decode.map Time.millisToPosix)
                (Decode.field "author" Decode.string)
                (Decode.field "category" Decode.string)
                (Decode.field "body" Decode.string)
                (Decode.field "restricted" Decode.bool)
            )
        )


messageIdDecoder : Decoder Int
messageIdDecoder =
    Decode.field "messageId" Decode.int


noteIdDecoder : Decoder Int
noteIdDecoder =
    Decode.field "id" Decode.int
