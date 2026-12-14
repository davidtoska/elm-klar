module Api exposing
    ( Balance
    , Dashboard
    , Department
    , DepartmentDetail
    , DepartmentInfo
    , Failure
    , Labelled
    , Leave
    , OnboardingTask
    , Page
    , Review
    , Writes
    , andMap
    , balanceDecoder
    , choiceParams
    , dashboardDecoder
    , departmentDecoder
    , departmentDetailDecoder
    , departmentsDecoder
    , download
    , get
    , keyFor
    , leaveDecoder
    , leavePageDecoder
    , listUrl
    , moment
    , noWrites
    , onboardingDecoder
    , onboardingTaskDecoder
    , optional
    , pageDecoder
    , rangeParams
    , retryBody
    , reviewDecoder
    , reviewPageDecoder
    , send
    , sendIn
    , settleWrite
    , toProblem
    , toSubmission
    )

{-| The HTTP boundary: paths, JSON, and the mapping of failures to Klar problems.
The session is an HttpOnly cookie, so no token is handled here.
-}

import Browser.Navigation as Nav
import Dict exposing (Dict)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Time
import Url.Builder


{-| A moment in JSON is Unix milliseconds, in a field named `at` or ending in `At`.
This is the one decoder for it; text is never turned into a moment.
-}
moment : Decoder Time.Posix
moment =
    D.map Time.millisToPosix D.int


type alias Page a =
    { items : List a, total : Int, page : Int, pageSize : Int }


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


type alias Failure =
    { status : Int, code : String, message : String, fields : Dict String String }



-- Decoders


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


optional : String -> Decoder a -> Decoder (Maybe a)
optional name decoder =
    D.maybe (D.field name decoder)


pageDecoder : Decoder a -> Decoder (Page a)
pageDecoder item =
    D.map4 Page (D.field "items" (D.list item)) (D.field "total" D.int) (D.field "page" D.int) (D.field "pageSize" D.int)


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



-- Request bodies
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


{-| A write that asks for the server's messages in the language of the screen (`en`, `nb`):
the sign-in, whose answer is shown before any preference is known to the server.
-}
sendIn : String -> String -> String -> String -> E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
sendIn language method path key body decoder toMsg =
    requestWith [ Http.header "Accept-Language" language ] method path (Just key) (Just body) decoder toMsg


request : String -> String -> Maybe String -> Maybe E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
request =
    requestWith []


requestWith : List Http.Header -> String -> String -> Maybe String -> Maybe E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
requestWith extra method path key body decoder toMsg =
    Http.request
        { method = method
        , headers = extra ++ (key |> Maybe.map (\k -> [ Http.header "Idempotency-Key" k ]) |> Maybe.withDefault [])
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


toProblem : Failure -> Remote.Problem
toProblem failure =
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


{-| The server answer as the form's submission outcome: per-field messages (422), a
message without fields as one problem on the form, anything else as a status problem.
-}
toSubmission : Failure -> Submission.Error
toSubmission failure =
    if failure.status == 422 || failure.status == 400 then
        if Dict.isEmpty failure.fields then
            Submission.Rejected [ { field = "", message = failure.message } ]

        else
            Submission.Rejected (Dict.toList failure.fields |> List.map (\( field, message ) -> { field = field, message = message }))

    else
        Submission.Failed (toProblem failure)


{-| A file the server sends with `Content-Disposition: attachment`: the page stays.
-}
download : String -> Cmd msg
download =
    Nav.load



-- Idempotency keys


{-| The writes of one page: a counter for new keys, and the key of a request that
failed in transit, so that the retry of the same body is the same write.
-}
type alias Writes =
    { counter : Int, pending : Maybe ( String, String ) }


noWrites : Writes
noWrites =
    { counter = 0, pending = Nothing }


{-| The key for a write with this body. A request that failed with no answer
(network, timeout, 5xx) keeps its key, so the server can recognise the repeat.
The seed is the one the page got at start (`Context.keySeed`).
-}
keyFor : String -> String -> E.Value -> Writes -> ( String, Writes )
keyFor seed scope body writes =
    let
        encoded =
            E.encode 0 body

        fresh =
            let
                key =
                    seed ++ "-" ++ scope ++ "-" ++ String.fromInt writes.counter
            in
            ( key, { counter = writes.counter + 1, pending = Just ( key, encoded ) } )
    in
    case writes.pending of
        Just ( key, previous ) ->
            if previous == encoded then
                ( key, writes )

            else
                fresh

        Nothing ->
            fresh


{-| After a reply: an answer from the server settles the key; no answer keeps it.
-}
settleWrite : Result Failure a -> Writes -> Writes
settleWrite result writes =
    case result of
        Ok _ ->
            { writes | pending = Nothing }

        Err failure ->
            if failure.status == 0 || failure.status >= 500 then
                writes

            else
                { writes | pending = Nothing }


{-| True when the failure left the key of the request in place.
-}
retryBody : Writes -> Bool
retryBody writes =
    writes.pending /= Nothing


{-| The address of one page of a server list, from the list's own request: `page` and
`pageSize` (the list says offset and limit; this is the one place that maps them), the first
sort column as `sort` and `dir`, the search as `q`, then the filters of the page and the
list's own parameters. An empty value is left out.
-}
listUrl : String -> List ( String, String ) -> ServerList.Request -> String
listUrl path filters asked =
    let
        sort =
            case asked.query.sort of
                ( column, direction ) :: _ ->
                    [ Url.Builder.string "sort" (Table.columnName column)
                    , Url.Builder.string "dir"
                        (if direction == Table.Descending then
                            "desc"

                         else
                            "asc"
                        )
                    ]

                [] ->
                    []

        search =
            if String.isEmpty (String.trim asked.query.search) then
                []

            else
                [ Url.Builder.string "q" (String.trim asked.query.search) ]
    in
    Url.Builder.absolute [ "api", path ]
        ([ Url.Builder.int "page" (asked.offset // max 1 asked.limit + 1)
         , Url.Builder.int "pageSize" asked.limit
         ]
            ++ sort
            ++ search
            ++ List.map (\( name, value ) -> Url.Builder.string name value) (List.filter (\( _, value ) -> value /= "") (filters ++ asked.params))
        )


{-| One comma-separated parameter per choice field of the filter bar, read with `Rule.valuesOf`.
-}
choiceParams : List (Rule.Field row) -> List String -> ServerList.Request -> List ( String, String )
choiceParams fields names asked =
    List.filterMap
        (\name ->
            Rule.valuesOf fields name asked.rule
                |> Maybe.map (\values -> ( name, String.join "," values ))
        )
        names


{-| `from` and `to` of a date field limited by "between" in the filter bar. A half-typed
condition asks for nothing.
-}
rangeParams : String -> ServerList.Request -> List ( String, String )
rangeParams field asked =
    case conditionOn field asked.rule of
        Just condition ->
            case ( condition.operator, condition.values ) of
                ( Rule.Between, [ from, to ] ) ->
                    if String.length from == 10 && String.length to == 10 then
                        [ ( "from", from ), ( "to", to ) ]

                    else
                        []

                _ ->
                    []

        Nothing ->
            []


conditionOn : String -> Rule.Rule -> Maybe Rule.Condition
conditionOn field rule =
    case rule of
        Rule.ConditionRule condition ->
            if condition.field == field then
                Just condition

            else
                Nothing

        Rule.GroupRule group ->
            if group.negated then
                Nothing

            else
                List.filterMap (conditionOn field) group.children |> List.head
