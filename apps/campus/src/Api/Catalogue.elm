module Api.Catalogue exposing
    ( Course
    , CourseRow
    , CourseSection
    , Department
    , Prerequisite
    , Room
    , SearchGroup
    , SearchHit
    , Staff
    , StaffRow
    , StaffSection
    , courseDecoder
    , courseRowDecoder
    , departmentsDecoder
    , roomDecoder
    , roomsDecoder
    , searchDecoder
    , staffDecoder
    , staffRowDecoder
    )

{-| The types and decoders of the catalogue: courses, staff, rooms, departments and the answer of
the search. No transport here.
-}

import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)


type alias Department =
    { id : Int, name : String }


type alias CourseRow =
    { id : Int
    , code : String
    , title : String
    , departmentId : Int
    , department : String
    , yearLevel : Int
    , kind : String
    , credits : Int
    , active : Bool
    , version : Int
    }


type alias Prerequisite =
    { courseId : Int
    , code : String
    , title : String
    , minMark : Int
    , allowConcurrent : Bool
    }


type alias CourseSection =
    { id : Int
    , name : String
    , block : String
    , capacity : Int
    , enrolled : Int
    , waiting : Int
    , status : String
    , term : String
    }


type alias Course =
    { id : Int
    , code : String
    , title : String
    , departmentId : Int
    , department : String
    , yearLevel : Int
    , kind : String
    , credits : Int
    , weeklyLessons : Int
    , doubleLesson : Bool
    , requiresRoomType : Maybe String
    , description : String
    , active : Bool
    , version : Int
    , prerequisites : List Prerequisite
    , sections : List CourseSection
    }


type alias StaffRow =
    { id : Int
    , number : String
    , firstName : String
    , lastName : String
    , kind : String
    , department : String
    , email : String
    , phone : String
    , active : Bool
    , maxWeeklyLessons : Int
    , version : Int
    }


type alias StaffSection =
    { id : Int
    , name : String
    , block : String
    , course : String
    , role : String
    , enrolled : Int
    , capacity : Int
    }


type alias Staff =
    { id : Int
    , number : String
    , firstName : String
    , lastName : String
    , kind : String
    , departmentId : Maybe Int
    , department : String
    , email : String
    , phone : String
    , active : Bool
    , maxWeeklyLessons : Int
    , version : Int
    , sections : List StaffSection
    , homeroomGroups : List String
    }


type alias Room =
    { id : Int
    , code : String
    , building : String
    , floor : Int
    , capacity : Int
    , roomType : String
    , active : Bool
    , version : Int
    , lessonsWeek : Int
    }


type alias SearchHit =
    { id : Int, label : String, detail : String, path : String }


type alias SearchGroup =
    { kind : String, more : Bool, items : List SearchHit }


str : String -> Decoder String
str name =
    Decode.oneOf [ Decode.field name Decode.string, Decode.succeed "" ]


{-| A flag the server may send as a boolean or as 0 and 1.
-}
flag : String -> Decoder Bool
flag name =
    Decode.field name
        (Decode.oneOf [ Decode.bool, Decode.map (\n -> n /= 0) Decode.int ])


departmentsDecoder : Decoder (List Department)
departmentsDecoder =
    Decode.list (Decode.map2 Department (Decode.field "id" Decode.int) (Decode.field "name" Decode.string))


courseRowDecoder : Decoder CourseRow
courseRowDecoder =
    Decode.succeed CourseRow
        |> req "id" Decode.int
        |> req "code" Decode.string
        |> req "title" Decode.string
        |> req "departmentId" Decode.int
        |> req "department" Decode.string
        |> req "yearLevel" Decode.int
        |> req "kind" Decode.string
        |> req "credits" Decode.int
        |> (\d -> Decode.map2 (|>) (flag "active") d)
        |> req "version" Decode.int


courseDecoder : Decoder Course
courseDecoder =
    Decode.succeed Course
        |> req "id" Decode.int
        |> req "code" Decode.string
        |> req "title" Decode.string
        |> req "departmentId" Decode.int
        |> req "department" Decode.string
        |> req "yearLevel" Decode.int
        |> req "kind" Decode.string
        |> req "credits" Decode.int
        |> req "weeklyLessons" Decode.int
        |> (\d -> Decode.map2 (|>) (flag "doubleLesson") d)
        |> (\d -> Decode.map2 (|>) (Decode.oneOf [ Decode.field "requiresRoomType" (Decode.nullable Decode.string), Decode.succeed Nothing ]) d)
        |> (\d -> Decode.map2 (|>) (str "description") d)
        |> (\d -> Decode.map2 (|>) (flag "active") d)
        |> req "version" Decode.int
        |> req "prerequisites" (Decode.list prerequisiteDecoder)
        |> req "sections" (Decode.list courseSectionDecoder)


prerequisiteDecoder : Decoder Prerequisite
prerequisiteDecoder =
    Decode.succeed Prerequisite
        |> req "courseId" Decode.int
        |> req "code" Decode.string
        |> req "title" Decode.string
        |> req "minMark" Decode.int
        |> (\d -> Decode.map2 (|>) (flag "allowConcurrent") d)


courseSectionDecoder : Decoder CourseSection
courseSectionDecoder =
    Decode.succeed CourseSection
        |> req "id" Decode.int
        |> req "name" Decode.string
        |> (\d -> Decode.map2 (|>) (Decode.field "block" (Decode.oneOf [ Decode.string, Decode.map String.fromInt Decode.int ])) d)
        |> req "capacity" Decode.int
        |> req "enrolled" Decode.int
        |> req "waiting" Decode.int
        |> req "status" Decode.string
        |> req "term" Decode.string


staffRowDecoder : Decoder StaffRow
staffRowDecoder =
    Decode.succeed StaffRow
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "firstName" Decode.string
        |> req "lastName" Decode.string
        |> req "kind" Decode.string
        |> (\d -> Decode.map2 (|>) (str "department") d)
        |> (\d -> Decode.map2 (|>) (str "email") d)
        |> (\d -> Decode.map2 (|>) (str "phone") d)
        |> (\d -> Decode.map2 (|>) (flag "active") d)
        |> req "maxWeeklyLessons" Decode.int
        |> req "version" Decode.int


staffDecoder : Decoder Staff
staffDecoder =
    Decode.succeed Staff
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "firstName" Decode.string
        |> req "lastName" Decode.string
        |> req "kind" Decode.string
        |> (\d -> Decode.map2 (|>) (Api.Json.maybeInt "departmentId") d)
        |> (\d -> Decode.map2 (|>) (str "department") d)
        |> (\d -> Decode.map2 (|>) (str "email") d)
        |> (\d -> Decode.map2 (|>) (str "phone") d)
        |> (\d -> Decode.map2 (|>) (flag "active") d)
        |> req "maxWeeklyLessons" Decode.int
        |> req "version" Decode.int
        |> req "sections" (Decode.list staffSectionDecoder)
        |> req "homeroomGroups" (Decode.list (Decode.field "name" Decode.string))


staffSectionDecoder : Decoder StaffSection
staffSectionDecoder =
    Decode.succeed StaffSection
        |> req "id" Decode.int
        |> req "name" Decode.string
        |> (\d -> Decode.map2 (|>) (Decode.field "block" (Decode.oneOf [ Decode.string, Decode.map String.fromInt Decode.int ])) d)
        |> req "course" Decode.string
        |> req "role" Decode.string
        |> req "enrolled" Decode.int
        |> req "capacity" Decode.int


roomDecoder : Decoder Room
roomDecoder =
    Decode.succeed Room
        |> req "id" Decode.int
        |> req "code" Decode.string
        |> req "building" Decode.string
        |> req "floor" Decode.int
        |> req "capacity" Decode.int
        |> req "type" Decode.string
        |> (\d -> Decode.map2 (|>) (flag "active") d)
        |> req "version" Decode.int
        |> (\d -> Decode.map2 (|>) (Decode.oneOf [ Decode.field "lessonsWeek" Decode.int, Decode.succeed 0 ]) d)


roomsDecoder : Decoder (List Room)
roomsDecoder =
    Decode.list roomDecoder


{-| `{ q, groups : [ { kind, more, items : [ { id, label, detail, path } ] } ] }`.
-}
searchDecoder : Decoder (List SearchGroup)
searchDecoder =
    Decode.field "groups"
        (Decode.list
            (Decode.map3 SearchGroup
                (Decode.field "kind" Decode.string)
                (flag "more")
                (Decode.field "items"
                    (Decode.list
                        (Decode.map4 SearchHit
                            (Decode.field "id" Decode.int)
                            (Decode.field "label" Decode.string)
                            (str "detail")
                            (Decode.field "path" Decode.string)
                        )
                    )
                )
            )
        )
