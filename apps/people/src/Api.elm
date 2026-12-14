module Api exposing
    ( Balance
    , Dashboard
    , DemoUser
    , Department
    , DepartmentDetail
    , DepartmentInfo
    , Detail
    , Employee
    , EmployeeOption
    , Failure
    , HistoryEntry
    , Labelled
    , Leave
    , Me
    , OnboardingTask
    , Page
    , Review
    , SearchResult
    , User
    , balanceDecoder
    , dashboardDecoder
    , demoUsersDecoder
    , departmentDetailDecoder
    , departmentsDecoder
    , detailDecoder
    , employeeOptionsDecoder
    , employeePageDecoder
    , failureProblem
    , get
    , historyPageDecoder
    , leaveDecoder
    , leavePageDecoder
    , meDecoder
    , moment
    , onboardingDecoder
    , onboardingTaskDecoder
    , reviewDecoder
    , reviewPageDecoder
    , searchDecoder
    , send
    , sessionBody
    , userDecoder
    )

{-| The HTTP boundary: paths, JSON, and the mapping of failures to Klar problems.
The session is an HttpOnly cookie, so no token is handled here.
-}

import Dict exposing (Dict)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Remote as Remote
import Time


{-| A moment in JSON is Unix milliseconds, in a field named `at` or ending in `At`.
This is the one decoder for it; text is never turned into a moment.
-}
moment : Decoder Time.Posix
moment =
    D.map Time.millisToPosix D.int


type alias User =
    { id : Int, employeeId : Int, email : String, name : String, role : String }


{-| A demo user listed by the server (only when it runs with --demo). The demo
password is `people-<name before the @>-1`, written in the README.
-}
type alias DemoUser =
    { name : String, email : String, role : String }


demoUsersDecoder : Decoder (List DemoUser)
demoUsersDecoder =
    D.list (D.map3 DemoUser (D.field "name" D.string) (D.field "email" D.string) (D.field "role" D.string))


type alias Me =
    { user : User, preferences : D.Value, permissions : List String }


type alias Employee =
    { id : Int
    , number : String
    , firstName : String
    , lastName : String
    , email : String
    , phone : String
    , title : String
    , departmentId : Int
    , departmentName : String
    , managerId : Int
    , managerName : String
    , status : String
    , location : String
    , employmentType : String
    , hireDate : String
    }


type alias Detail =
    { employee : Employee
    , birthDate : Maybe String
    , address : Maybe String
    , emergencyName : Maybe String
    , emergencyPhone : Maybe String
    , emergencyRelation : Maybe String
    , salary : Maybe Int
    , currency : Maybe String
    , bonusPercent : Maybe Int
    , version : Int
    , updatedAt : Time.Posix
    , seesPersonal : Bool
    , seesCompensation : Bool
    , canEdit : Bool
    }


type alias Page a =
    { items : List a, total : Int, page : Int, pageSize : Int }


type alias HistoryEntry =
    { id : Int, at : Time.Posix, actor : String, field : String, old : String, new : String }


type alias Department =
    { id : Int, name : String, parentId : Int, headName : String, employeeCount : Int, depth : Int }


type alias Labelled =
    { label : String, value : Int }


type alias Dashboard =
    { scope : String
    , headcount : Int
    , onLeaveToday : Int
    , pendingLeave : Int
    , openReviews : Int
    , onboarding : Int
    , byDepartment : List Labelled
    , hiresPerMonth : List Labelled
    , leaveByKind : List Labelled
    }


type alias OnboardingTask =
    { id : Int, title : String, dueDate : String, done : Bool, doneAt : Maybe Time.Posix }


type alias DepartmentInfo =
    { id : Int, name : String, parentId : Int, headId : Int, headName : String, costCenter : String, employeeCount : Int }


type alias DepartmentDetail =
    { department : DepartmentInfo, children : List DepartmentInfo }


type alias Balance =
    { year : Int, entitlement : Int, used : Int, pending : Int, remaining : Int }


type alias Leave =
    { id : Int
    , kind : String
    , startDate : String
    , endDate : String
    , days : Int
    , status : String
    , reason : String
    , decidedByName : String
    , decisionComment : String
    , canCancel : Bool
    }


type alias Review =
    { id : Int
    , employeeId : Int
    , employeeName : String
    , reviewerName : String
    , period : String
    , rating : Int
    , status : String
    , summary : String
    , canEdit : Bool
    }


type alias SearchResult =
    { employees : List Employee, departments : List Department }


type alias EmployeeOption =
    { id : Int, name : String, number : String, title : String }


type alias Failure =
    { status : Int, code : String, message : String, fields : Dict String String }



-- Decoders


userDecoder : Decoder User
userDecoder =
    D.map5 User (D.field "id" D.int) (D.field "employeeId" D.int) (D.field "email" D.string) (D.field "name" D.string) (D.field "role" D.string)


meDecoder : Decoder Me
meDecoder =
    D.map3 Me (D.field "user" userDecoder) (D.field "preferences" D.value) (D.field "permissions" (D.list D.string))


employeeDecoder : Decoder Employee
employeeDecoder =
    D.succeed Employee
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "firstName" D.string)
        |> andMap (D.field "lastName" D.string)
        |> andMap (D.field "email" D.string)
        |> andMap (D.field "phone" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "departmentId" D.int)
        |> andMap (D.field "departmentName" D.string)
        |> andMap (D.field "managerId" D.int)
        |> andMap (D.field "managerName" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "location" D.string)
        |> andMap (D.field "employmentType" D.string)
        |> andMap (D.field "hireDate" D.string)


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


optional : String -> Decoder a -> Decoder (Maybe a)
optional name decoder =
    D.maybe (D.field name decoder)


detailDecoder : Decoder Detail
detailDecoder =
    D.succeed Detail
        |> andMap employeeDecoder
        |> andMap (optional "birthDate" D.string)
        |> andMap (optional "address" D.string)
        |> andMap (optional "emergencyName" D.string)
        |> andMap (optional "emergencyPhone" D.string)
        |> andMap (optional "emergencyRelation" D.string)
        |> andMap (optional "salary" D.int)
        |> andMap (optional "currency" D.string)
        |> andMap (optional "bonusPercent" D.int)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "updatedAt" moment)
        |> andMap (D.at [ "access", "seesPersonal" ] D.bool)
        |> andMap (D.at [ "access", "seesCompensation" ] D.bool)
        |> andMap (D.at [ "access", "canEdit" ] D.bool)


pageDecoder : Decoder a -> Decoder (Page a)
pageDecoder item =
    D.map4 Page (D.field "items" (D.list item)) (D.field "total" D.int) (D.field "page" D.int) (D.field "pageSize" D.int)


employeePageDecoder : Decoder (Page Employee)
employeePageDecoder =
    pageDecoder employeeDecoder


historyPageDecoder : Decoder (Page HistoryEntry)
historyPageDecoder =
    pageDecoder
        (D.map6 HistoryEntry (D.field "id" D.int) (D.field "at" moment) (D.field "actor" D.string) (D.field "field" D.string) (D.field "old" D.string) (D.field "new" D.string))


departmentDecoder : Decoder Department
departmentDecoder =
    D.map6 Department
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "parentId" D.int)
        (D.field "headName" D.string)
        (D.field "employeeCount" D.int)
        (D.oneOf [ D.field "depth" D.int, D.succeed 0 ])


departmentsDecoder : Decoder (List Department)
departmentsDecoder =
    D.field "items" (D.list departmentDecoder)


{-| The answer of the search used by the command palette.
-}
searchDecoder : Decoder SearchResult
searchDecoder =
    D.map2 SearchResult
        (D.field "employees" (D.list employeeDecoder))
        (D.field "departments" (D.list departmentDecoder))


labelledDecoder : Decoder (List Labelled)
labelledDecoder =
    D.list (D.map2 Labelled (D.field "label" D.string) (D.field "value" D.int))


dashboardDecoder : Decoder Dashboard
dashboardDecoder =
    D.succeed Dashboard
        |> andMap (D.field "scope" D.string)
        |> andMap (D.field "headcount" D.int)
        |> andMap (D.field "onLeaveToday" D.int)
        |> andMap (D.field "pendingLeave" D.int)
        |> andMap (D.field "openReviews" D.int)
        |> andMap (D.field "onboarding" D.int)
        |> andMap (D.field "headcountByDepartment" labelledDecoder)
        |> andMap (D.field "hiresPerMonth" labelledDecoder)
        |> andMap (D.field "leaveDaysByKind" labelledDecoder)


onboardingTaskDecoder : Decoder OnboardingTask
onboardingTaskDecoder =
    D.map5 OnboardingTask
        (D.field "id" D.int)
        (D.field "title" D.string)
        (D.oneOf [ D.field "dueDate" D.string, D.succeed "" ])
        (D.field "done" D.bool)
        (D.field "doneAt" (D.nullable moment))


onboardingDecoder : Decoder (List OnboardingTask)
onboardingDecoder =
    D.field "items" (D.list onboardingTaskDecoder)


departmentInfoDecoder : Decoder DepartmentInfo
departmentInfoDecoder =
    D.map7 DepartmentInfo
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "parentId" D.int)
        (D.field "headId" D.int)
        (D.field "headName" D.string)
        (D.field "costCenter" D.string)
        (D.field "employeeCount" D.int)


departmentDetailDecoder : Decoder DepartmentDetail
departmentDetailDecoder =
    D.map2 DepartmentDetail (D.field "department" departmentInfoDecoder) (D.field "children" (D.list departmentInfoDecoder))


balanceDecoder : Decoder Balance
balanceDecoder =
    D.map5 Balance (D.field "year" D.int) (D.field "entitlement" D.int) (D.field "used" D.int) (D.field "pending" D.int) (D.field "remaining" D.int)


leaveDecoder : Decoder Leave
leaveDecoder =
    D.succeed Leave
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "startDate" D.string)
        |> andMap (D.field "endDate" D.string)
        |> andMap (D.field "days" D.int)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "reason" D.string)
        |> andMap (D.field "decidedByName" D.string)
        |> andMap (D.field "decisionComment" D.string)
        |> andMap (D.field "canCancel" D.bool)


leavePageDecoder : Decoder (Page Leave)
leavePageDecoder =
    pageDecoder leaveDecoder


reviewDecoder : Decoder Review
reviewDecoder =
    D.succeed Review
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "employeeName" D.string)
        |> andMap (D.field "reviewerName" D.string)
        |> andMap (D.field "period" D.string)
        |> andMap (D.field "rating" D.int)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "summary" D.string)
        |> andMap (D.field "canEdit" D.bool)


reviewPageDecoder : Decoder (Page Review)
reviewPageDecoder =
    pageDecoder reviewDecoder


employeeOptionsDecoder : Decoder (List EmployeeOption)
employeeOptionsDecoder =
    D.field "items" (D.list (D.map4 EmployeeOption (D.field "id" D.int) (D.field "name" D.string) (D.field "number" D.string) (D.field "title" D.string)))



-- Request bodies


sessionBody : String -> String -> E.Value
sessionBody email password =
    E.object [ ( "email", E.string email ), ( "password", E.string password ) ]



-- Requests


get : String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
get path decoder toMsg =
    request "GET" path Nothing Nothing decoder toMsg


{-| A write. The key makes a retry of the same request safe: the server answers the
first result again instead of writing twice.
-}
send : String -> String -> String -> E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
send method path key body decoder toMsg =
    request method path (Just key) (Just body) decoder toMsg


request : String -> String -> Maybe String -> Maybe E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
request method path key body decoder toMsg =
    Http.request
        { method = method
        , headers = key |> Maybe.map (\k -> [ Http.header "Idempotency-Key" k ]) |> Maybe.withDefault []
        , url = path
        , body = body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        , expect =
            Http.expectStringResponse toMsg
                (\response ->
                    case response of
                        Http.GoodStatus_ _ raw ->
                            if String.trim raw == "" then
                                D.decodeString decoder "null" |> Result.mapError (\_ -> unreadable)

                            else
                                D.decodeString decoder raw |> Result.mapError (\_ -> unreadable)

                        Http.BadStatus_ metadata raw ->
                            D.decodeString
                                (D.map3 (Failure metadata.statusCode)
                                    (D.field "code" D.string)
                                    (D.field "message" D.string)
                                    (D.oneOf [ D.field "fields" (D.dict D.string), D.succeed Dict.empty ])
                                )
                                raw
                                |> Result.withDefault (Failure metadata.statusCode "server" "The server could not complete this request." Dict.empty)
                                |> Err

                        Http.Timeout_ ->
                            Err (Failure 0 "timeout" "The reply took too long." Dict.empty)

                        Http.NetworkError_ ->
                            Err (Failure 0 "network" "The connection was interrupted." Dict.empty)

                        Http.BadUrl_ _ ->
                            Err (Failure 0 "url" "The request address was invalid." Dict.empty)
                )
        , timeout = Just 30000
        , tracker = Nothing
        }


unreadable : Failure
unreadable =
    Failure 0 "decode" "The server reply could not be read." Dict.empty


failureProblem : Failure -> Remote.Problem
failureProblem failure =
    Remote.problem
        (case failure.status of
            401 ->
                Remote.unauthorized

            403 ->
                Remote.forbidden

            404 ->
                Remote.notFound

            409 ->
                Remote.conflict

            422 ->
                Remote.validation

            429 ->
                Remote.tooManyRequests

            0 ->
                if failure.code == "timeout" then
                    Remote.timeout

                else
                    Remote.network

            _ ->
                Remote.server
        )
        |> Remote.withCode failure.code
        |> Remote.withDetail failure.message
