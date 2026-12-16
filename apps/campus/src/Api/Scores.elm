module Api.Scores exposing (Book, Cell, Row, bookDecoder, conflictCells, emptyCell, encodeCell)

{-| The gradebook as the grid reads it (`GET /api/sections/{id}/gradebook`: students with their score
cells and the grade scale) and the cell of `PUT /api/sections/{id}/scores` (S16). No transport here.
-}

import Api.Gradebook as Gradebook exposing (Assessment, Category)
import Api.Json exposing (req)
import Dict exposing (Dict)
import Grading
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode


{-| One score. `points` is the value as the grid holds it (points, not tenths): a typed value with
two decimals stays as typed until the page refuses it. `version` is 0 for a score that does not exist yet.
-}
type alias Cell =
    { points : Maybe Float, flag : String, comment : String, version : Int }


type alias Row =
    { studentId : Int
    , number : String
    , name : String
    , scores : Dict Int Cell
    }


type alias Book =
    { sectionId : Int
    , name : String
    , term : String
    , gradeStatus : String
    , gradeNote : String
    , editable : Bool
    , lockedReason : String
    , teaches : Bool
    , categories : List Category
    , assessments : List Assessment
    , rows : List Row
    , bands : List Grading.Band
    }


emptyCell : Cell
emptyCell =
    { points = Nothing, flag = "none", comment = "", version = 0 }


bookDecoder : Decoder Book
bookDecoder =
    Decode.succeed Book
        |> req "sectionId" Decode.int
        |> req "name" Decode.string
        |> req "term" Decode.string
        |> req "gradeStatus" Decode.string
        |> req "gradeNote" Decode.string
        |> req "editable" Decode.bool
        |> req "lockedReason" Decode.string
        |> req "teaches" Decode.bool
        |> req "categories" (Decode.list Gradebook.categoryDecoder)
        |> req "assessments" (Decode.list Gradebook.assessmentDecoder)
        |> req "students" (Decode.list rowDecoder)
        |> Decode.map2 (|>) (Decode.at [ "scale", "bands" ] (Decode.list bandDecoder))


bandDecoder : Decoder Grading.Band
bandDecoder =
    Decode.map2 Grading.Band (Decode.field "mark" Decode.string) (Decode.field "minBp" Decode.int)


rowDecoder : Decoder Row
rowDecoder =
    Decode.map4 Row
        (Decode.field "studentId" Decode.int)
        (Decode.field "number" Decode.string)
        (Decode.map2 (\first last -> first ++ " " ++ last) (Decode.field "firstName" Decode.string) (Decode.field "lastName" Decode.string))
        (Decode.field "scores" (Decode.list scoreDecoder) |> Decode.map Dict.fromList)


scoreDecoder : Decoder ( Int, Cell )
scoreDecoder =
    Decode.map2 Tuple.pair
        (Decode.field "assessmentId" Decode.int)
        (Decode.map4 Cell
            (Decode.field "pointsX10" (Decode.nullable Decode.int) |> Decode.map (Maybe.map (\x10 -> toFloat x10 / 10)))
            (Decode.field "flag" Decode.string)
            (Decode.field "comment" Decode.string)
            (Decode.field "version" Decode.int)
        )


{-| The cells of a 409 `conflict` body (`current.cells`): what the server holds now, by (student, assessment).
-}
conflictCells : Encode.Value -> List ( ( Int, Int ), Cell )
conflictCells body =
    let
        one =
            Decode.map3 (\s a c -> ( ( s, a ), c ))
                (Decode.field "studentId" Decode.int)
                (Decode.field "assessmentId" Decode.int)
                (scoreDecoder |> Decode.map Tuple.second)
    in
    Decode.decodeValue (Decode.at [ "current", "cells" ] (Decode.list one)) body
        |> Result.withDefault []


{-| A cell of the save body. The points are tenths, rounded from what was typed.
-}
encodeCell : { studentId : Int, assessmentId : Int } -> Cell -> Encode.Value
encodeCell ids cell =
    Encode.object
        [ ( "studentId", Encode.int ids.studentId )
        , ( "assessmentId", Encode.int ids.assessmentId )
        , ( "pointsX10", cell.points |> Maybe.map (\p -> Encode.int (round (p * 10))) |> Maybe.withDefault Encode.null )
        , ( "flag", Encode.string cell.flag )
        , ( "comment", Encode.string cell.comment )
        , ( "version", Encode.int cell.version )
        ]
