module Api.Approvals exposing
    ( Approval
    , Approvals
    , Blocker
    , CloseStatus
    , Counts
    , Done
    , IvStudent
    , Override
    , Year
    , approvalsDecoder
    , closeStatusDecoder
    , doneDecoder
    )

{-| The approvals queue (`GET /api/grades/approvals`) and the close status of a term (`GET
/api/terms/{id}/close-status`), S18. No transport here.
-}

import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)


type alias Override =
    { name : String, finalMark : String, suggestion : String, reason : String }


type alias IvStudent =
    { name : String, absenceBp : Int, absentLessons : Int, heldLessons : Int }


type alias Approval =
    { id : Int
    , version : Int
    , name : String
    , teachers : String
    , students : Int
    , distribution : List ( String, Int )
    , lastDistribution : List ( String, Int )
    , overrides : List Override
    , ivList : List IvStudent
    }


type alias Counts =
    { open : Int, submitted : Int, returned : Int, approved : Int }


type alias Approvals =
    { termId : Int, counts : Counts, items : List Approval }


markCount : Decoder ( String, Int )
markCount =
    Decode.map2 Tuple.pair (Decode.field "mark" Decode.string) (Decode.field "count" Decode.int)


approvalsDecoder : Decoder Approvals
approvalsDecoder =
    Decode.map3 Approvals
        (Decode.field "termId" Decode.int)
        (Decode.field "counts"
            (Decode.map4 Counts
                (Decode.field "open" Decode.int)
                (Decode.field "submitted" Decode.int)
                (Decode.field "returned" Decode.int)
                (Decode.field "approved" Decode.int)
            )
        )
        (Decode.field "items" (Decode.list approvalDecoder))


approvalDecoder : Decoder Approval
approvalDecoder =
    Decode.succeed Approval
        |> req "id" Decode.int
        |> req "version" Decode.int
        |> req "name" Decode.string
        |> req "teachers" Decode.string
        |> req "students" Decode.int
        |> req "distribution" (Decode.list markCount)
        |> req "lastDistribution" (Decode.list markCount)
        |> req "overrides" (Decode.list overrideDecoder)
        |> req "ivList" (Decode.list ivDecoder)


overrideDecoder : Decoder Override
overrideDecoder =
    Decode.map4 Override
        (Decode.field "name" Decode.string)
        (Decode.field "finalMark" Decode.string)
        (Decode.field "suggestion" Decode.string)
        (Decode.field "reason" Decode.string)


ivDecoder : Decoder IvStudent
ivDecoder =
    Decode.map4 IvStudent
        (Decode.field "name" Decode.string)
        (Decode.field "absenceBp" Decode.int)
        (Decode.field "absentLessons" Decode.int)
        (Decode.field "heldLessons" Decode.int)


type alias Blocker =
    { sectionId : Int, name : String, gradeStatus : String, missing : Int }


type alias Year =
    { yearLevel : Int, open : Int, submitted : Int, returned : Int, approved : Int }


type alias CloseStatus =
    { termId : Int
    , name : String
    , status : String
    , sections : Int
    , years : List Year
    , blockers : List Blocker
    , ready : Bool
    , enrolments : Int
    , students : Int
    , endsOn : String
    , lessonsLeft : Int
    }


closeStatusDecoder : Decoder CloseStatus
closeStatusDecoder =
    Decode.succeed CloseStatus
        |> req "termId" Decode.int
        |> req "name" Decode.string
        |> req "status" Decode.string
        |> req "sections" Decode.int
        |> req "years" (Decode.list yearDecoder)
        |> req "blockers" (Decode.list blockerDecoder)
        |> req "ready" Decode.bool
        |> req "enrolments" Decode.int
        |> req "students" Decode.int
        |> req "endsOn" Decode.string
        |> req "lessonsLeft" Decode.int


yearDecoder : Decoder Year
yearDecoder =
    Decode.map5 Year
        (Decode.field "yearLevel" Decode.int)
        (Decode.field "open" Decode.int)
        (Decode.field "submitted" Decode.int)
        (Decode.field "returned" Decode.int)
        (Decode.field "approved" Decode.int)


blockerDecoder : Decoder Blocker
blockerDecoder =
    Decode.map4 Blocker
        (Decode.field "sectionId" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "gradeStatus" Decode.string)
        (Decode.field "missing" Decode.int)


{-| The answer of an approval, a return and the close: what the page needs to show a result.
-}
type alias Done =
    { name : String, cards : Int, enrolmentsCompleted : Int }


doneDecoder : Decoder Done
doneDecoder =
    Decode.map3 Done
        (Decode.oneOf [ Decode.field "name" Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "cards" Decode.int, Decode.succeed 0 ])
        (Decode.oneOf [ Decode.field "enrolmentsCompleted" Decode.int, Decode.succeed 0 ])
