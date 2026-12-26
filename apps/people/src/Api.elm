module Api exposing
    ( Department
    , DepartmentDetail
    , DepartmentInfo
    , Failure
    , Page
    , Writes
    , andMap
    , choiceParams
    , current
    , departmentDecoder
    , departmentDetailDecoder
    , departmentsDecoder
    , download
    , get
    , keyFor
    , listUrl
    , moment
    , noWrites
    , optional
    , pageDecoder
    , rangeParams
    , retryBody
    , send
    , settleWrite
    , toProblem
    , toSubmission
    , upload
    )

{-| The HTTP boundary: paths, JSON, and the mapping of failures to Klar problems.
The session is an HttpOnly cookie, so no token is handled here.
-}

import Browser.Navigation as Nav
import Copy.Permission as Permission
import Dict exposing (Dict)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Locale as Locale exposing (Locale)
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


type alias DepartmentInfo =
    { id : Int, name : String, parentId : Int, headId : Int, headName : String, costCenter : String, employeeCount : Int }


type alias DepartmentDetail =
    { department : DepartmentInfo, children : List DepartmentInfo }


{-| A refusal. `current` is the JSON of the record as the server has it now, which a 409 for an
old version carries; it is text, so that a failure can be compared, and is read with `current`.
-}
type alias Failure =
    { status : Int, code : String, message : String, fields : Dict String String, current : String }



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



-- Request bodies
-- Requests


{-| A read. Every request, this one too, says the language of the screen in
`Accept-Language` (`en`, `nb`), so the server's messages follow the chosen locale
before any preference has reached it (the sign-in) and after it changed.
-}
get : Locale -> String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
get locale path decoder toMsg =
    request locale "GET" path Nothing Http.emptyBody Nothing decoder toMsg


{-| A write. The key makes a retry of the same request safe: the server answers the
first result again instead of writing twice.
-}
send : Locale -> String -> String -> String -> E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
send locale method path key body decoder toMsg =
    request locale method path (Just key) (Http.jsonBody body) Nothing decoder toMsg


{-| A file with its fields as `multipart/form-data`. `tracker` names the transfer for its
progress and for `Http.cancel`; the time limit is longer, for a slow line.
-}
upload : Locale -> String -> String -> String -> List Http.Part -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
upload locale path key tracker parts decoder toMsg =
    request locale "POST" path (Just key) (Http.multipartBody parts) (Just tracker) decoder toMsg


request : Locale -> String -> String -> Maybe String -> Http.Body -> Maybe String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
request locale method path key body tracker decoder toMsg =
    Http.request
        { method = method
        , headers = Http.header "Accept-Language" (Locale.toCode locale) :: (key |> Maybe.map (\k -> [ Http.header "Idempotency-Key" k ]) |> Maybe.withDefault [])
        , url = path
        , body = body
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
                                (D.map4 (Failure metadata.statusCode)
                                    (D.field "code" D.string)
                                    (D.field "message" D.string |> D.map (Permission.inWords locale))
                                    (D.oneOf [ D.field "fields" (D.dict D.string), D.succeed Dict.empty ])
                                    (D.oneOf [ D.field "current" D.value |> D.map (E.encode 0), D.succeed "" ])
                                )
                                raw
                                |> Result.withDefault (Failure metadata.statusCode "server" "The server could not complete this request." Dict.empty "")
                                |> Err

                        Http.Timeout_ ->
                            Err (Failure 0 "timeout" "The reply took too long." Dict.empty "")

                        Http.NetworkError_ ->
                            Err (Failure 0 "network" "The connection was interrupted." Dict.empty "")

                        Http.BadUrl_ _ ->
                            Err (Failure 0 "url" "The request address was invalid." Dict.empty "")
                )
        , timeout =
            Just
                (if tracker == Nothing then
                    30000

                 else
                    120000
                )
        , tracker = tracker
        }


unreadable : Failure
unreadable =
    Failure 0 "decode" "The server reply could not be read." Dict.empty ""


{-| The record as it is now, when the write was refused because somebody else saved it first.
-}
current : Decoder a -> Failure -> Maybe a
current decoder failure =
    if failure.status == 409 && failure.code == "conflict" then
        D.decodeString decoder failure.current |> Result.toMaybe

    else
        Nothing


{-| The failure as Klar shows it. The code is kept where somebody can use it: a session that
ended (the shell reads it) and a fault to report. A refusal says what is wrong in its text,
and a code beside it ("forbidden") would only be noise to the reader.
-}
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
        |> (if failure.status == 401 || failure.status == 0 || failure.status >= 500 then
                Remote.withCode failure.code

            else
                identity
           )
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
