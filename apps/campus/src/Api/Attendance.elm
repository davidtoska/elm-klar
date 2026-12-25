module Api.Attendance exposing
    ( DayAnswer
    , DayLesson
    , Homeroom
    , MyDay
    , Pupil
    , Register
    , RegisterRow
    , Reminded
    , ReturnedSection
    , Saved
    , Status(..)
    , ToGrade
    , dayDecoder
    , missingDaysDecoder
    , myDayDecoder
    , registerDecoder
    , remindedDecoder
    , savedDecoder
    , statusCode
    , statusFromString
    , statusToString
    )

{-| The types and decoders of registers (S12): the day's lessons with their state, one register
and the answer of saving it. No transport here.
-}

import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)


{-| A mark. The one-letter codes are the labels of the grid's choice column.
-}
type Status
    = Present
    | Absent
    | Late
    | Excused
    | Activity


statusToString : Status -> String
statusToString status =
    case status of
        Present ->
            "present"

        Absent ->
            "absent"

        Late ->
            "late"

        Excused ->
            "excused"

        Activity ->
            "activity"


statusFromString : String -> Status
statusFromString text =
    case text of
        "absent" ->
            Absent

        "late" ->
            Late

        "excused" ->
            Excused

        "activity" ->
            Activity

        _ ->
            Present


statusCode : Status -> String
statusCode status =
    case status of
        Present ->
            "P"

        Absent ->
            "A"

        Late ->
            "L"

        Excused ->
            "E"

        Activity ->
            "S"


type alias DayLesson =
    { id : Int
    , section : String
    , courseTitle : String
    , date : String
    , period : Int
    , startsMin : Int
    , endsMin : Int
    , room : String
    , teacher : String
    , substitute : String
    , state : String
    , present : Int
    , absent : Int
    , late : Int
    , excused : Int
    }


type alias DayAnswer =
    { date : String
    , items : List DayLesson
    , taken : Int
    , missing : Int
    , rateBp : Maybe Int
    }


{-| What came of "Remind teachers": `skipped` counts them all, the other two say why.
-}
type alias Reminded =
    { reminded : Int, skipped : Int, recentlyReminded : Int, noAccount : Int }


remindedDecoder : Decoder Reminded
remindedDecoder =
    Decode.map4 Reminded
        (Decode.field "reminded" Decode.int)
        (Decode.field "skipped" Decode.int)
        (Decode.field "recentlyReminded" Decode.int)
        (Decode.field "noAccount" Decode.int)


type alias ReturnedSection =
    { sectionId : Int, name : String, note : String }


type alias ToGrade =
    { assessmentId : Int, sectionId : Int, section : String, title : String, due : String, open : Int }


type alias Pupil =
    { studentId : Int, name : String }


type alias Homeroom =
    { groupId : Int, group : String, absent : List Pupil, near : List Pupil }


type alias MyDay =
    { date : String
    , today : Bool
    , items : List DayLesson
    , returned : List ReturnedSection
    , toGrade : List ToGrade
    , homeroom : List Homeroom
    }


type alias RegisterRow =
    { studentId : Int
    , name : String
    , number : String
    , medical : Bool
    , status : Status
    , minutes : Maybe Int
    , note : String
    , noticeId : Maybe Int
    }


type alias Register =
    { id : Int
    , section : String
    , courseTitle : String
    , date : String
    , period : Int
    , startsMin : Int
    , endsMin : Int
    , room : String
    , version : Int
    , taken : Bool
    , cancelled : Bool
    , rows : List RegisterRow
    , canTake : Bool
    , lockReason : String
    , takenBy : String
    }


type alias Saved =
    { present : Int, absent : Int, late : Int, excused : Int, version : Int }


dayLessonDecoder : Decoder DayLesson
dayLessonDecoder =
    Decode.succeed DayLesson
        |> req "id" Decode.int
        |> req "section" Decode.string
        |> req "courseTitle" Decode.string
        |> req "date" Decode.string
        |> req "period" Decode.int
        |> req "startsMin" Decode.int
        |> req "endsMin" Decode.int
        |> req "room" Decode.string
        |> req "teacher" Decode.string
        |> req "substitute" Decode.string
        |> req "state" Decode.string
        |> req "present" Decode.int
        |> req "absent" Decode.int
        |> req "late" Decode.int
        |> req "excused" Decode.int


dayDecoder : Decoder DayAnswer
dayDecoder =
    Decode.map5 DayAnswer
        (Decode.field "date" Decode.string)
        (Decode.field "items" (Decode.list dayLessonDecoder))
        (Decode.at [ "tiles", "taken" ] Decode.int)
        (Decode.at [ "tiles", "missing" ] Decode.int)
        (Decode.at [ "tiles", "marks" ] Decode.int
            |> Decode.andThen
                (\marks ->
                    -- without a taken register there is no rate, which is not the same as nobody came
                    if marks == 0 then
                        Decode.succeed Nothing

                    else
                        Decode.at [ "tiles", "rateBp" ] (Decode.map Just Decode.int)
                )
        )


myDayDecoder : Decoder MyDay
myDayDecoder =
    let
        listOr name decoder =
            Decode.oneOf [ Decode.field name (Decode.list decoder), Decode.succeed [] ]

        pupil =
            Decode.map2 Pupil (Decode.field "studentId" Decode.int) (Decode.field "name" Decode.string)
    in
    Decode.map6 MyDay
        (Decode.field "date" Decode.string)
        (Decode.field "today" Decode.bool)
        (Decode.field "items" (Decode.list dayLessonDecoder))
        (listOr "returned"
            (Decode.map3 ReturnedSection
                (Decode.field "sectionId" Decode.int)
                (Decode.field "name" Decode.string)
                (Decode.field "note" Decode.string)
            )
        )
        (listOr "toGrade"
            (Decode.map6 ToGrade
                (Decode.field "assessmentId" Decode.int)
                (Decode.field "sectionId" Decode.int)
                (Decode.field "section" Decode.string)
                (Decode.field "title" Decode.string)
                (Decode.field "due" Decode.string)
                (Decode.field "open" Decode.int)
            )
        )
        (listOr "homeroom"
            (Decode.map4 Homeroom
                (Decode.field "groupId" Decode.int)
                (Decode.field "group" Decode.string)
                (listOr "absent" pupil)
                (listOr "near" pupil)
            )
        )


missingDaysDecoder : Decoder (List String)
missingDaysDecoder =
    Decode.field "days" (Decode.list Decode.string)


rowDecoder : Decoder RegisterRow
rowDecoder =
    Decode.succeed RegisterRow
        |> req "studentId" Decode.int
        |> req "name" Decode.string
        |> req "number" Decode.string
        |> req "medical" Decode.bool
        |> req "status" (Decode.map statusFromString Decode.string)
        |> req "minutesLate" (Decode.nullable Decode.int)
        |> req "note" Decode.string
        |> req "noticeId" (Decode.nullable Decode.int)


registerDecoder : Decoder Register
registerDecoder =
    let
        lesson name decoder =
            Decode.map2 (|>) (Decode.at [ "lesson", name ] decoder)
    in
    Decode.succeed Register
        |> lesson "id" Decode.int
        |> lesson "section" Decode.string
        |> lesson "courseTitle" Decode.string
        |> lesson "date" Decode.string
        |> lesson "period" Decode.int
        |> lesson "startsMin" Decode.int
        |> lesson "endsMin" Decode.int
        |> lesson "room" Decode.string
        |> lesson "version" Decode.int
        |> lesson "registerStatus" (Decode.map ((==) "taken") Decode.string)
        |> lesson "status" (Decode.map ((==) "cancelled") Decode.string)
        |> req "rows" (Decode.list rowDecoder)
        |> req "canTake" Decode.bool
        |> req "lockReason" Decode.string
        |> req "takenBy" Decode.string


savedDecoder : Decoder Saved
savedDecoder =
    Decode.map5 Saved
        (Decode.field "present" Decode.int)
        (Decode.field "absent" Decode.int)
        (Decode.field "late" Decode.int)
        (Decode.field "excused" Decode.int)
        (Decode.at [ "lesson", "version" ] Decode.int)
