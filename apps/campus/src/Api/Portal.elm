module Api.Portal exposing
    ( AbsenceNotice
    , Assessment
    , CardRow
    , Child
    , Family
    , Grades
    , Section
    , Today
    , cardsDecoder
    , childrenDecoder
    , familyDecoder
    , gradesDecoder
    , noticeDecoder
    )

{-| The guardian portal (`/api/portal/...`), S20: the children with today's lessons, the published
grades of a child, the published report cards, and the answer to a reported absence.
No transport here.
-}

import Api.Json exposing (listDecoder, maybeInt, maybeString, req)
import Json.Decode as Decode exposing (Decoder)


type alias Today =
    { period : Int, startsMin : Int, endsMin : Int, course : String, room : String, status : String }


type alias Child =
    { id : Int
    , number : String
    , firstName : String
    , lastName : String
    , yearLevel : Int
    , group : String
    , today : List Today
    , lessons : Int
    , absent : Int
    , excused : Int
    , late : Int
    , newCards : Int
    }


{-| The children, and the messages the guardian has not read: they belong to the guardian, not to one child.
-}
type alias Family =
    { children : List Child, unreadMessages : Int }


type alias Assessment =
    { id : Int
    , title : String
    , category : String
    , maxPointsX10 : Int
    , pointsX10 : Maybe Int
    , flag : String
    , dueOn : Maybe String
    }


type alias Section =
    { id : Int
    , name : String
    , term : String
    , finalMark : String
    , percentBp : Maybe Int
    , mark : String
    , assessments : List Assessment
    }


type alias Grades =
    { showsRunningAverage : Bool, sections : List Section }


type alias CardRow =
    { id : Int, term : String, issuedOn : String, correctedOn : Maybe String }


type alias AbsenceNotice =
    { marksChanged : Int }


todayDecoder : Decoder Today
todayDecoder =
    Decode.succeed Today
        |> req "period" Decode.int
        |> req "startsMin" Decode.int
        |> req "endsMin" Decode.int
        |> req "course" Decode.string
        |> req "room" Decode.string
        |> req "status" Decode.string


childDecoder : Decoder Child
childDecoder =
    let
        attendance name =
            Decode.at [ "attendance", name ] Decode.int
    in
    Decode.succeed Child
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "firstName" Decode.string
        |> req "lastName" Decode.string
        |> req "yearLevel" Decode.int
        |> req "group" Decode.string
        |> req "today" (Decode.list todayDecoder)
        |> Decode.map2 (|>) (attendance "lessons")
        |> Decode.map2 (|>) (attendance "absent")
        |> Decode.map2 (|>) (attendance "excused")
        |> Decode.map2 (|>) (attendance "late")
        |> req "newCards" Decode.int


familyDecoder : Decoder Family
familyDecoder =
    Decode.map2 Family childrenDecoder (Decode.field "unreadMessages" Decode.int)


childrenDecoder : Decoder (List Child)
childrenDecoder =
    listDecoder childDecoder


assessmentDecoder : Decoder Assessment
assessmentDecoder =
    Decode.succeed Assessment
        |> req "id" Decode.int
        |> req "title" Decode.string
        |> req "category" Decode.string
        |> req "maxPointsX10" Decode.int
        |> Decode.map2 (|>) (maybeInt "pointsX10")
        |> req "flag" Decode.string
        |> Decode.map2 (|>) (maybeString "dueOn")


sectionDecoder : Decoder Section
sectionDecoder =
    Decode.succeed Section
        |> req "sectionId" Decode.int
        |> req "section" Decode.string
        |> req "term" Decode.string
        |> req "finalMark" Decode.string
        |> Decode.map2 (|>) (maybeInt "percentBp")
        |> req "mark" Decode.string
        |> req "assessments" (Decode.list assessmentDecoder)


gradesDecoder : Decoder Grades
gradesDecoder =
    Decode.map2 Grades
        (Decode.field "showsRunningAverage" Decode.bool)
        (Decode.field "sections" (Decode.list sectionDecoder))


cardsDecoder : Decoder (List CardRow)
cardsDecoder =
    listDecoder
        (Decode.succeed CardRow
            |> req "id" Decode.int
            |> req "term" Decode.string
            |> req "issuedOn" Decode.string
            |> Decode.map2 (|>) (maybeString "correctedOn")
        )


noticeDecoder : Decoder AbsenceNotice
noticeDecoder =
    Decode.map AbsenceNotice (Decode.field "marksChanged" Decode.int)
