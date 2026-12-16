module Api.ReportCards exposing
    ( Card
    , Course
    , GradeFigures
    , GradesReport
    , Group
    , Item
    , Line
    , Listing
    , Published
    , SectionFigures
    , Term
    , cardDecoder
    , gradesReportDecoder
    , listingDecoder
    , publishedDecoder
    , termsDecoder
    )

{-| The report cards (`/api/report-cards`) and the grades report (`/api/reports/grades`), S19.
No transport here.
-}

import Api.Json exposing (maybeInt, req)
import Json.Decode as Decode exposing (Decoder)


type alias Group =
    { id : Int, name : String, yearLevel : Int, students : Int, draft : Int, published : Int }


type alias Item =
    { id : Int, status : String, studentId : Int, number : String, name : String, lines : Int, hasComment : Bool }


type alias Listing =
    { termId : Int, groups : List Group, items : List Item }


type alias Term =
    { id : Int, name : String, status : String }


type alias Published =
    { published : Int }


type alias Line =
    { courseCode : String
    , courseTitle : String
    , teacherName : String
    , percentBp : Maybe Int
    , mark : String
    , credits : Int
    , comment : String
    }


type alias Card =
    { id : Int
    , version : Int
    , status : String
    , studentId : Int
    , studentName : String
    , number : String
    , group : String
    , term : String
    , school : String
    , issuedOn : String
    , signatory : String
    , homeroomComment : String
    , lessons : Int
    , days : Int
    , absentLessons : Int
    , excusedLessons : Int
    , lateLessons : Int
    , lines : List Line
    }


type alias GradeFigures =
    { marks : Int, distribution : List ( String, Int ), passRateBp : Int, ivShareBp : Int }


type alias Course =
    { code : String, title : String, figures : GradeFigures }


type alias SectionFigures =
    { id : Int, name : String, course : String, averageBp : Maybe Int, figures : GradeFigures }


type alias GradesReport =
    { termId : Int, total : GradeFigures, courses : List Course, sections : List SectionFigures }


termsDecoder : Decoder (List Term)
termsDecoder =
    Decode.list
        (Decode.map3 Term
            (Decode.field "id" Decode.int)
            (Decode.field "name" Decode.string)
            (Decode.field "status" Decode.string)
        )


groupDecoder : Decoder Group
groupDecoder =
    Decode.succeed Group
        |> req "groupId" Decode.int
        |> req "name" Decode.string
        |> req "yearLevel" Decode.int
        |> req "students" Decode.int
        |> req "draft" Decode.int
        |> req "published" Decode.int


itemDecoder : Decoder Item
itemDecoder =
    Decode.succeed Item
        |> req "id" Decode.int
        |> req "status" Decode.string
        |> req "studentId" Decode.int
        |> req "number" Decode.string
        |> req "name" Decode.string
        |> req "lines" Decode.int
        |> req "hasComment" (Decode.oneOf [ Decode.bool, Decode.map (\n -> n /= 0) Decode.int ])


listingDecoder : Decoder Listing
listingDecoder =
    Decode.map3 Listing
        (Decode.field "termId" Decode.int)
        (Decode.field "groups" (Decode.list groupDecoder))
        (Decode.field "items" (Decode.list itemDecoder))


publishedDecoder : Decoder Published
publishedDecoder =
    Decode.map Published (Decode.field "published" Decode.int)


lineDecoder : Decoder Line
lineDecoder =
    Decode.succeed Line
        |> req "courseCode" Decode.string
        |> req "courseTitle" Decode.string
        |> req "teacherName" Decode.string
        |> Decode.map2 (|>) (maybeInt "percentBp")
        |> req "mark" Decode.string
        |> req "credits" Decode.int
        |> req "comment" Decode.string


cardDecoder : Decoder Card
cardDecoder =
    let
        absence name =
            Decode.at [ "absence", name ] Decode.int
    in
    Decode.succeed Card
        |> req "id" Decode.int
        |> req "version" Decode.int
        |> req "status" Decode.string
        |> req "studentId" Decode.int
        |> req "studentName" Decode.string
        |> req "number" Decode.string
        |> req "group" Decode.string
        |> req "term" Decode.string
        |> req "school" Decode.string
        |> req "issuedOn" Decode.string
        |> req "signatory" Decode.string
        |> req "homeroomComment" Decode.string
        |> Decode.map2 (|>) (absence "lessons")
        |> Decode.map2 (|>) (absence "days")
        |> Decode.map2 (|>) (absence "absentLessons")
        |> Decode.map2 (|>) (absence "excusedLessons")
        |> Decode.map2 (|>) (absence "lateLessons")
        |> req "lines" (Decode.list lineDecoder)


markCount : Decoder ( String, Int )
markCount =
    Decode.map2 Tuple.pair (Decode.field "mark" Decode.string) (Decode.field "count" Decode.int)


figuresDecoder : Decoder GradeFigures
figuresDecoder =
    Decode.map4 GradeFigures
        (Decode.field "marks" Decode.int)
        (Decode.field "distribution" (Decode.list markCount))
        (Decode.field "passRateBp" Decode.int)
        (Decode.field "ivShareBp" Decode.int)


gradesReportDecoder : Decoder GradesReport
gradesReportDecoder =
    Decode.map4 GradesReport
        (Decode.field "termId" Decode.int)
        (Decode.field "total" figuresDecoder)
        (Decode.field "courses"
            (Decode.list
                (Decode.map3 Course
                    (Decode.field "code" Decode.string)
                    (Decode.field "title" Decode.string)
                    figuresDecoder
                )
            )
        )
        (Decode.field "sections"
            (Decode.list
                (Decode.map5 SectionFigures
                    (Decode.field "sectionId" Decode.int)
                    (Decode.field "name" Decode.string)
                    (Decode.field "course" Decode.string)
                    (maybeInt "averageBp")
                    figuresDecoder
                )
            )
        )
