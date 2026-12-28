module Api.FinalGrades exposing (Book, Row, bookDecoder, encodeRow)

{-| The final grades of one section (`GET /api/sections/{id}/final-grades`, S17, 5.5) and the row of the
save body. No transport here.
-}

import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode


{-| `finalMark` is "" until a mark is stored; the page starts such a row with the suggestion.
-}
type alias Row =
    { studentId : Int
    , number : String
    , name : String
    , yearLevel : Int
    , version : Int
    , percentBp : Maybe Int
    , shownTenths : Maybe Int
    , suggestion : String
    , absenceBp : Int
    , absentLessons : Int
    , heldLessons : Int
    , overLimit : Bool
    , finalMark : String
    , reason : String
    , comment : String
    }


type alias Book =
    { sectionId : Int
    , version : Int
    , name : String
    , term : String
    , gradeStatus : String
    , gradeNote : String
    , editable : Bool
    , lockedReason : String
    , teaches : Bool
    , rows : List Row
    }


bookDecoder : Decoder Book
bookDecoder =
    Decode.succeed Book
        |> req "sectionId" Decode.int
        |> req "version" Decode.int
        |> req "name" Decode.string
        |> req "term" Decode.string
        |> req "gradeStatus" Decode.string
        |> req "gradeNote" Decode.string
        |> req "editable" Decode.bool
        |> req "lockedReason" Decode.string
        |> req "teaches" Decode.bool
        |> req "rows" (Decode.list rowDecoder)


rowDecoder : Decoder Row
rowDecoder =
    Decode.succeed Row
        |> req "studentId" Decode.int
        |> req "number" Decode.string
        |> Decode.map2 (|>) (Decode.map2 (\first last -> first ++ " " ++ last) (Decode.field "firstName" Decode.string) (Decode.field "lastName" Decode.string))
        |> req "yearLevel" Decode.int
        |> req "version" Decode.int
        |> req "percentBp" (Decode.nullable Decode.int)
        |> req "shownTenths" (Decode.nullable Decode.int)
        |> req "suggestion" Decode.string
        |> req "absenceBp" Decode.int
        |> req "absentLessons" Decode.int
        |> req "heldLessons" Decode.int
        |> req "overAbsenceLimit" Decode.bool
        |> req "finalMark" Decode.string
        |> req "reason" Decode.string
        |> req "comment" Decode.string


encodeRow : Row -> Encode.Value
encodeRow row =
    Encode.object
        [ ( "studentId", Encode.int row.studentId )
        , ( "finalMark", Encode.string row.finalMark )
        , ( "reason", Encode.string row.reason )
        , ( "comment", Encode.string row.comment )
        , ( "version", Encode.int row.version )
        ]
