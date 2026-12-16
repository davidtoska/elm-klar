module Api.Gradebook exposing
    ( Assessment
    , Category
    , Gradebook
    , GradebookRow
    , StudentAssessment
    , StudentGrades
    , StudentSection
    , assessmentDecoder
    , categoryDecoder
    , decoder
    , rowDecoder
    , studentGradesDecoder
    )

{-| The answers of `GET /api/gradebooks`, `GET /api/sections/{id}/gradebook` (the setup part of it)
and `GET /api/students/{id}/grades` (S15). No transport here.
-}

import Api.Json exposing (maybeInt, maybeString, req)
import Json.Decode as Decode exposing (Decoder)


type alias GradebookRow =
    { id : Int
    , name : String
    , courseCode : String
    , students : Int
    , gradeStatus : String
    , assessments : Int
    , graded : Int
    , categories : Int
    , teachers : String
    , classAverageBp : Maybe Int
    }


rowDecoder : Decoder GradebookRow
rowDecoder =
    Decode.succeed GradebookRow
        |> req "id" Decode.int
        |> req "name" Decode.string
        |> req "courseCode" Decode.string
        |> req "students" Decode.int
        |> req "gradeStatus" Decode.string
        |> req "assessments" Decode.int
        |> req "graded" Decode.int
        |> req "categories" Decode.int
        |> req "teachers" Decode.string
        |> req "classAverageBp" (Decode.nullable Decode.int)


type alias Category =
    { id : Int, version : Int, name : String, weight : Int, dropLowest : Int }


type alias Assessment =
    { id : Int
    , version : Int
    , categoryId : Int
    , title : String
    , maxPointsX10 : Int
    , dueOn : Maybe String
    , counts : Bool
    , published : Bool
    }


type alias Gradebook =
    { sectionId : Int
    , name : String
    , term : String
    , gradeStatus : String
    , gradeNote : String
    , editable : Bool
    , lockedReason : String
    , categories : List Category
    , assessments : List Assessment
    , students : Int
    }


decoder : Decoder Gradebook
decoder =
    Decode.succeed Gradebook
        |> req "sectionId" Decode.int
        |> req "name" Decode.string
        |> req "term" Decode.string
        |> req "gradeStatus" Decode.string
        |> req "gradeNote" Decode.string
        |> req "editable" Decode.bool
        |> req "lockedReason" Decode.string
        |> req "categories" (Decode.list categoryDecoder)
        |> req "assessments" (Decode.list assessmentDecoder)
        |> req "students" (Decode.map List.length (Decode.list Decode.value))


categoryDecoder : Decoder Category
categoryDecoder =
    Decode.succeed Category
        |> req "id" Decode.int
        |> req "version" Decode.int
        |> req "name" Decode.string
        |> req "weight" Decode.int
        |> req "dropLowest" Decode.int


assessmentDecoder : Decoder Assessment
assessmentDecoder =
    Decode.succeed Assessment
        |> req "id" Decode.int
        |> req "version" Decode.int
        |> req "categoryId" Decode.int
        |> req "title" Decode.string
        |> req "maxPointsX10" Decode.int
        |> (\d -> Decode.map2 (|>) (maybeString "dueOn") d)
        |> req "counts" Decode.bool
        |> req "published" Decode.bool


type alias StudentAssessment =
    { title : String
    , category : String
    , maxPointsX10 : Int
    , pointsX10 : Maybe Int
    , flag : String
    , published : Bool
    }


type alias StudentSection =
    { sectionId : Int
    , section : String
    , term : String
    , gradeStatus : String
    , finalMark : String
    , percentBp : Maybe Int
    , shownTenths : Maybe Int
    , mark : String
    , assessments : List StudentAssessment
    }


type alias StudentGrades =
    { sections : List StudentSection }


studentGradesDecoder : Decoder StudentGrades
studentGradesDecoder =
    Decode.map StudentGrades (Decode.field "sections" (Decode.list sectionDecoder))


sectionDecoder : Decoder StudentSection
sectionDecoder =
    Decode.succeed StudentSection
        |> req "sectionId" Decode.int
        |> req "section" Decode.string
        |> req "term" Decode.string
        |> req "gradeStatus" Decode.string
        |> req "finalMark" Decode.string
        |> (\d -> Decode.map2 (|>) (maybeInt "percentBp") d)
        |> (\d -> Decode.map2 (|>) (maybeInt "shownTenths") d)
        |> req "mark" Decode.string
        |> req "assessments" (Decode.list studentAssessmentDecoder)


studentAssessmentDecoder : Decoder StudentAssessment
studentAssessmentDecoder =
    Decode.succeed StudentAssessment
        |> req "title" Decode.string
        |> req "category" Decode.string
        |> req "maxPointsX10" Decode.int
        |> (\d -> Decode.map2 (|>) (maybeInt "pointsX10") d)
        |> req "flag" Decode.string
        |> req "published" Decode.bool
