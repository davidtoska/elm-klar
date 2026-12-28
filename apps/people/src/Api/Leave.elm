module Api.Leave exposing
    ( Approver
    , Away
    , BulkRow
    , Card
    , Comment
    , Detail
    , FollowUp
    , Holiday
    , LeaveType
    , LedgerRow
    , Preview
    , Request
    , SelfCert
    , Spell
    , Step
    , TabFacts
    , Trail
    , YearUse
    , absencePreviewPath
    , balancesDecoder
    , balancesPath
    , bulkDecoder
    , detailDecoder
    , followUpDecoder
    , holidaysDecoder
    , ledgerDecoder
    , previewDecoder
    , previewPath
    , requestDecoder
    , requestsDecoder
    , stepsDecoder
    , tabDecoder
    , typesDecoder
    , viewsDecoder
    )

{-| The leave endpoints and what the client reads of them. Amounts are centidays
(`1250` is 12.5 days); moments are Unix milliseconds (`Api.moment`).
-}

import Api exposing (andMap)
import Api.Document exposing (Certificate)
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Klar.SavedViews as SavedViews
import Time
import Url.Builder


{-| A kind of leave with the two bits of its policy the form needs.
-}
type alias LeaveType =
    { code : String, nameEn : String, nameNb : String, hasBalance : Bool, halfDays : Bool, chain : String }


{-| One card of the balance: what is available, taken and planned in a leave year.
For a type without a balance (sick leave) `spells` and `daysC` count the last 12 months.
-}
type alias Card =
    { code : String
    , hasBalance : Bool
    , year : Int
    , projected : Bool
    , grantedC : Int
    , carriedC : Int
    , takenC : Int
    , plannedC : Int
    , expiredC : Int
    , balanceC : Int
    , pendingC : Int
    , availableC : Int
    , carryExpiry : String
    , spells : Int
    , daysC : Int
    }


type alias LedgerRow =
    { id : Int, code : String, kind : String, effective : String, amountC : Int, requestId : Int, note : String }


type alias Holiday =
    { day : String, nameEn : String, nameNb : String }


type alias Request =
    { id : Int
    , employeeId : Int
    , employeeName : String
    , departmentName : String
    , code : String
    , startDate : String
    , endDate : String
    , halfStart : Bool
    , halfEnd : Bool
    , amountC : Int
    , days : Int
    , status : String
    , reason : String
    , needsCertificate : Bool
    , version : Int
    , createdAt : Time.Posix
    , decidedByName : String
    , decidedAt : Maybe Time.Posix
    , decisionComment : String
    , open : Bool
    , gradePercent : Int
    , registeredByName : String
    , canEdit : Bool
    , canCancel : Bool
    , canShorten : Bool
    }


type alias Approver =
    { employeeId : Int
    , name : String
    , decision : String
    , decidedAt : Maybe Time.Posix
    , comment : String
    , actingFor : Int
    , actingForName : String
    , override : Bool
    , escalated : Bool
    }


type alias Step =
    { id : Int, position : Int, label : String, quorum : String, due : String, status : String, approvers : List Approver }


type alias Comment =
    { id : Int, authorId : Int, authorName : String, body : String, createdAt : Time.Posix }


type alias Trail =
    { at : Time.Posix, userName : String, action : String, summary : String }


{-| `event` is the newest thing that happened to the request; it goes back with every step that is
taken, so that the server can tell the step from the same one before the request was changed.
-}
type alias Detail =
    { request : Request
    , event : Int
    , steps : List Step
    , flow : String
    , comments : List Comment
    , trail : List Trail
    , canDecide : Bool
    , canComment : Bool
    , canRevoke : Bool
    , questionAsked : Bool
    , certificate : Maybe Certificate
    , spell : Maybe Spell
    }


{-| Where a sick leave stands: day `day` of the `employerDays` the employer pays for (0 when
the country has no such period), and the follow-ups of a long one.
-}
type alias Spell =
    { day : Int, employerDays : Int, canReturn : Bool, followUps : List FollowUp }


{-| A follow-up of a long sick leave: the plan after four weeks (`plan`) or the dialogue
meeting after seven (`meeting`); `status` is `open`, `done` or `cancelled`.
-}
type alias FollowUp =
    { id : Int
    , requestId : Int
    , employeeId : Int
    , employeeName : String
    , kind : String
    , dueDay : String
    , status : String
    , note : String
    , doneByName : String
    , startDate : String
    , day : Int
    , canDo : Bool
    }


{-| What the server says before a request is sent: the facts, and the rules it would
refuse the request by (`fields`, keyed by the JSON names).
-}
type alias Preview =
    { fields : Dict String String
    , amountC : Int
    , days : Int
    , holidays : List Holiday
    , years : List YearUse
    , projected : Bool
    , teammates : List Away
    , coverageDays : List String
    , approvers : List String
    , needsCertificate : Bool
    , workDays : String
    , chain : String
    , status : String
    , selfCert : Maybe SelfCert
    , open : Bool
    }


{-| Spells in the last twelve months and the limits above which a certificate is needed.
-}
type alias SelfCert =
    { spells : Int, maxSpells : Int, maxDays : Int }


type alias YearUse =
    { year : Int, amountC : Int, availableC : Int, afterC : Int, projected : Bool }


type alias Away =
    { name : String, code : String, startDate : String, endDate : String, status : String, open : Bool }



-- Paths


balancesPath : Maybe Int -> Maybe Int -> String
balancesPath employee year =
    case employee of
        Just id ->
            Url.Builder.absolute [ "api", "employees", String.fromInt id, "leave-balances" ] (yearQuery year)

        Nothing ->
            Url.Builder.absolute [ "api", "leave", "balances", "me" ] (yearQuery year)


yearQuery : Maybe Int -> List Url.Builder.QueryParameter
yearQuery year =
    year |> Maybe.map (\y -> [ Url.Builder.int "year" y ]) |> Maybe.withDefault []


{-| The preview asks with the form's values; `requestId` leaves the request being edited
out of the overlap and balance rules.
-}
previewPath : Maybe Int -> { code : String, startDate : String, endDate : String, halfStart : Bool, halfEnd : Bool, reason : String } -> String
previewPath requestId v =
    Url.Builder.absolute [ "api", "leave", "preview" ]
        ([ Url.Builder.string "type" v.code
         , Url.Builder.string "startDate" v.startDate
         , Url.Builder.string "endDate" v.endDate
         , Url.Builder.string "halfStart" (boolText v.halfStart)
         , Url.Builder.string "halfEnd" (boolText v.halfEnd)
         , Url.Builder.string "reason" v.reason
         ]
            ++ (requestId |> Maybe.map (\id -> [ Url.Builder.int "requestId" id ]) |> Maybe.withDefault [])
        )


{-| The preview of an absence that is only registered: for oneself or a direct report, an
open sick leave has no last day (`to` is empty).
-}
absencePreviewPath : Maybe Int -> { kind : String, from : String, to : String, grade : Int } -> String
absencePreviewPath employee v =
    Url.Builder.absolute [ "api", "leave", "preview" ]
        ([ Url.Builder.string "type" v.kind
         , Url.Builder.string "startDate" v.from
         , Url.Builder.string "endDate" v.to
         , Url.Builder.int "gradePercent" v.grade
         ]
            ++ (employee |> Maybe.map (\id -> [ Url.Builder.int "employeeId" id ]) |> Maybe.withDefault [])
        )


boolText : Bool -> String
boolText b =
    if b then
        "true"

    else
        "false"



-- Decoders


list : Decoder a -> Decoder (List a)
list item =
    D.oneOf [ D.list item, D.null [] ]


moment : String -> Decoder (Maybe Time.Posix)
moment name =
    D.oneOf [ D.field name (D.nullable Api.moment), D.succeed Nothing ]


typesDecoder : Decoder (List LeaveType)
typesDecoder =
    D.field "items"
        (list
            (D.map6 LeaveType
                (D.field "code" D.string)
                (D.field "nameEn" D.string)
                (D.field "nameNb" D.string)
                (D.field "hasBalance" D.bool)
                (D.at [ "policy", "halfDays" ] D.bool)
                (D.at [ "policy", "chain" ] D.string)
            )
        )


cardDecoder : Decoder Card
cardDecoder =
    D.succeed Card
        |> andMap (D.field "type" D.string)
        |> andMap (D.field "hasBalance" D.bool)
        |> andMap (D.field "year" D.int)
        |> andMap (D.field "projected" D.bool)
        |> andMap (D.field "grantedC" D.int)
        |> andMap (D.field "carriedC" D.int)
        |> andMap (D.field "takenC" D.int)
        |> andMap (D.field "plannedC" D.int)
        |> andMap (D.field "expiredC" D.int)
        |> andMap (D.field "balanceC" D.int)
        |> andMap (D.field "pendingC" D.int)
        |> andMap (D.field "availableC" D.int)
        |> andMap (D.field "carryExpiry" D.string)
        |> andMap (D.field "spells" D.int)
        |> andMap (D.field "daysC" D.int)


balancesDecoder : Decoder ( Int, List Card )
balancesDecoder =
    D.map2 Tuple.pair (D.field "year" D.int) (D.field "items" (list cardDecoder))


{-| What the Time off tab of a record says besides the balances: whether the viewer may
report an absence for the person, and the id of a sick leave without a last day.
-}
type alias TabFacts =
    { canRegister : Bool, openSpell : Maybe Int }


tabDecoder : Decoder ( List Card, TabFacts )
tabDecoder =
    D.map2 Tuple.pair
        (D.field "items" (list cardDecoder))
        (D.map2 TabFacts (D.field "canRegister" D.bool) (D.field "openSpell" (D.nullable D.int)))


ledgerDecoder : Decoder (List LedgerRow)
ledgerDecoder =
    D.field "items"
        (list
            (D.succeed LedgerRow
                |> andMap (D.field "id" D.int)
                |> andMap (D.field "type" D.string)
                |> andMap (D.field "kind" D.string)
                |> andMap (D.field "effective" D.string)
                |> andMap (D.field "amountC" D.int)
                |> andMap (D.field "requestId" D.int)
                |> andMap (D.field "note" D.string)
            )
        )


holidayDecoder : Decoder Holiday
holidayDecoder =
    D.map3 Holiday (D.field "day" D.string) (D.field "nameEn" D.string) (D.field "nameNb" D.string)


holidaysDecoder : Decoder (List Holiday)
holidaysDecoder =
    D.field "items" (list holidayDecoder)


requestDecoder : Decoder Request
requestDecoder =
    D.succeed Request
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "employeeName" D.string)
        |> andMap (D.field "departmentName" D.string)
        |> andMap (D.field "type" D.string)
        |> andMap (D.field "startDate" D.string)
        |> andMap (D.field "endDate" D.string)
        |> andMap (D.field "halfStart" D.bool)
        |> andMap (D.field "halfEnd" D.bool)
        |> andMap (D.field "amountC" D.int)
        |> andMap (D.field "days" D.int)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "reason" D.string)
        |> andMap (D.field "needsCertificate" D.bool)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "createdAt" Api.moment)
        |> andMap (D.field "decidedByName" D.string)
        |> andMap (moment "decidedAt")
        |> andMap (D.field "decisionComment" D.string)
        |> andMap (D.field "open" D.bool)
        |> andMap (D.field "gradePercent" D.int)
        |> andMap (D.field "registeredByName" D.string)
        |> andMap (D.field "canEdit" D.bool)
        |> andMap (D.field "canCancel" D.bool)
        |> andMap (D.field "canShorten" D.bool)


requestsDecoder : Decoder (List Request)
requestsDecoder =
    D.field "items" (list requestDecoder)


approverDecoder : Decoder Approver
approverDecoder =
    D.succeed Approver
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "decision" D.string)
        |> andMap (moment "decidedAt")
        |> andMap (D.field "comment" D.string)
        |> andMap (D.field "actingFor" D.int)
        |> andMap (D.field "actingForName" D.string)
        |> andMap (D.field "override" D.bool)
        |> andMap (D.field "escalated" D.bool)


stepsDecoder : Decoder (List Step)
stepsDecoder =
    list stepDecoder


stepDecoder : Decoder Step
stepDecoder =
    D.succeed Step
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "position" D.int)
        |> andMap (D.field "label" D.string)
        |> andMap (D.field "quorum" D.string)
        |> andMap (D.field "due" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "approvers" (list approverDecoder))


commentDecoder : Decoder Comment
commentDecoder =
    D.map5 Comment (D.field "id" D.int) (D.field "authorId" D.int) (D.field "authorName" D.string) (D.field "body" D.string) (D.field "createdAt" Api.moment)


trailDecoder : Decoder Trail
trailDecoder =
    D.map4 Trail (D.field "at" Api.moment) (D.field "userName" D.string) (D.field "action" D.string) (D.field "summary" D.string)


detailDecoder : Decoder Detail
detailDecoder =
    D.succeed Detail
        |> andMap (D.field "request" requestDecoder)
        |> andMap (D.field "event" D.int)
        |> andMap (D.field "steps" (list stepDecoder))
        |> andMap (D.field "flow" D.string)
        |> andMap (D.field "comments" (list commentDecoder))
        |> andMap (D.field "trail" (list trailDecoder))
        |> andMap (D.field "canDecide" D.bool)
        |> andMap (D.field "canComment" D.bool)
        |> andMap (D.field "canRevoke" D.bool)
        |> andMap (D.field "questionAsked" D.bool)
        |> andMap (D.maybe (D.field "certificate" Api.Document.certificateDecoder))
        |> andMap (D.field "spell" (D.nullable spellDecoder))


spellDecoder : Decoder Spell
spellDecoder =
    D.map4 Spell
        (D.field "day" D.int)
        (D.field "employerDays" D.int)
        (D.field "canReturn" D.bool)
        (D.field "followUps" (list followUpDecoder))


followUpDecoder : Decoder FollowUp
followUpDecoder =
    D.succeed FollowUp
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "requestId" D.int)
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "employeeName" D.string)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "dueDay" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "note" D.string)
        |> andMap (D.field "doneByName" D.string)
        |> andMap (D.field "startDate" D.string)
        |> andMap (D.field "day" D.int)
        |> andMap (D.field "canDo" D.bool)


previewDecoder : Decoder Preview
previewDecoder =
    D.succeed Preview
        |> andMap (D.oneOf [ D.field "fields" (D.dict D.string), D.succeed Dict.empty ])
        |> andMap (D.field "amountC" D.int)
        |> andMap (D.field "days" D.int)
        |> andMap (D.field "holidays" (list holidayDecoder))
        |> andMap (D.field "years" (list (D.map5 YearUse (D.field "year" D.int) (D.field "amountC" D.int) (D.field "availableC" D.int) (D.field "afterC" D.int) (D.field "projected" D.bool))))
        |> andMap (D.field "projected" D.bool)
        |> andMap (D.field "teammates" (list (D.map6 Away (D.field "name" D.string) (D.field "type" D.string) (D.field "startDate" D.string) (D.field "endDate" D.string) (D.field "status" D.string) (D.field "open" D.bool))))
        |> andMap (D.field "coverageDays" (list D.string))
        |> andMap (D.field "approvers" (list D.string))
        |> andMap (D.field "needsCertificate" D.bool)
        |> andMap (D.field "workDays" D.string)
        |> andMap (D.field "chain" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.maybe (D.field "selfCert" (D.map3 SelfCert (D.field "spells" D.int) (D.field "maxSpells" D.int) (D.field "maxDays" D.int))))
        |> andMap (D.field "open" D.bool)



-- Bulk decisions and saved views


{-| The answer of a bulk decision for one request: `code` is empty when it was decided.
-}
type alias BulkRow =
    { id : Int, ok : Bool, code : String }


bulkDecoder : Decoder (List BulkRow)
bulkDecoder =
    D.field "results" (list (D.map3 BulkRow (D.field "id" D.int) (D.field "ok" D.bool) (D.field "code" D.string)))


viewsDecoder : Decoder (List SavedViews.SavedView)
viewsDecoder =
    D.field "items" (list SavedViews.decoder)
