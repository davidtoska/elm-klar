module Api exposing
    ( DemoUser
    , Failure
    , ServiceName
    , Session
    , Team
    , User
    , UserTeam
    , ZoneStep
    , demoUsersDecoder
    , encodeMoment
    , endsSession
    , get
    , listUrl
    , moment
    , send
    , sentence
    , sessionDecoder
    , settle
    , toProblem
    , toSubmission
    )

{-| The one place that sends requests (COMMON 1.11). Every answer that is not a success is read into a
`Failure`; `toProblem` and `toSubmission` turn it into what Klar's components take. Moments are Unix
milliseconds (`moment`).
-}

import Dict exposing (Dict)
import Http
import Json.Decode as D
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Time
import Url.Builder


{-| Status 0 is no network, -1 a timeout, 200 with code `decode` an answer the decoder refused.
`current` is the record as the server has it, sent with a 409 `conflict` (COMMON 1.10).
-}
type alias Failure =
    { status : Int, code : String, message : String, fields : Dict String String, current : Maybe D.Value }


type alias UserTeam =
    { id : Int, key : String, name : String, isLead : Bool }


type alias User =
    { id : Int
    , name : String
    , email : String
    , role : String
    , title : String
    , timeZone : String
    , version : Int
    , teams : List UserTeam
    }


type alias Team =
    { id : Int, key : String, name : String }


{-| A live service, by the key a rule stores and the name a person knows.
-}
type alias ServiceName =
    { key : String, name : String }


{-| One moment from which a UTC offset holds, in Unix milliseconds, and the offset in minutes.
-}
type alias ZoneStep =
    { at : Int, minutes : Int }


type alias Session =
    { user : User
    , permissions : List String
    , preferences : D.Value
    , demo : Bool
    , now : Time.Posix
    , zoneName : String
    , zoneSteps : List ZoneStep
    , teams : List Team
    , services : List ServiceName
    , tags : List String
    }


type alias DemoUser =
    { name : String, email : String, role : String, title : String }



-- DECODERS


moment : D.Decoder Time.Posix
moment =
    D.map Time.millisToPosix D.int


encodeMoment : Time.Posix -> E.Value
encodeMoment posix =
    E.int (Time.posixToMillis posix)


sessionDecoder : D.Decoder Session
sessionDecoder =
    D.map3 (\session services tags -> session services tags)
        accountDecoder
        (D.field "services" (D.list (D.map2 ServiceName (D.field "key" D.string) (D.field "name" D.string))))
        (D.field "tags" (D.list D.string))


accountDecoder : D.Decoder (List ServiceName -> List String -> Session)
accountDecoder =
    D.map8 Session
        (D.field "user" userDecoder)
        (D.field "permissions" (D.list D.string))
        (D.field "preferences" D.value)
        (D.oneOf [ D.field "demo" D.bool, D.succeed False ])
        (D.field "now" moment)
        (D.at [ "zone", "name" ] D.string)
        (D.at [ "zone", "offsets" ] (D.list (D.map2 ZoneStep (D.field "at" D.int) (D.field "minutes" D.int))))
        (D.field "teams" (D.list (D.map3 Team (D.field "id" D.int) (D.field "key" D.string) (D.field "name" D.string))))


userDecoder : D.Decoder User
userDecoder =
    D.map8 User
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "email" D.string)
        (D.field "role" D.string)
        (D.field "title" D.string)
        (D.field "timeZone" D.string)
        (D.field "version" D.int)
        (D.field "teams" (D.list (D.map4 UserTeam (D.field "id" D.int) (D.field "key" D.string) (D.field "name" D.string) (D.field "isLead" D.bool))))


demoUsersDecoder : D.Decoder (List DemoUser)
demoUsersDecoder =
    D.field "items"
        (D.list
            (D.map4 DemoUser
                (D.field "name" D.string)
                (D.field "email" D.string)
                (D.field "role" D.string)
                (D.field "title" D.string)
            )
        )



-- REQUESTS


get : Locale -> String -> D.Decoder a -> (Result Failure a -> msg) -> Cmd msg
get locale path decoder toMsg =
    Http.request
        { method = "GET"
        , headers = [ Http.header "Accept-Language" (Locale.toCode locale) ]
        , url = "/api" ++ path
        , body = Http.emptyBody
        , expect = expect decoder toMsg
        , timeout = Just 20000
        , tracker = Nothing
        }


{-| A write. The key is the Idempotency-Key; a retry of the same change sends the same key.
-}
send : Locale -> String -> String -> String -> Maybe E.Value -> D.Decoder a -> (Result Failure a -> msg) -> Cmd msg
send locale method path key body decoder toMsg =
    Http.request
        { method = method
        , headers = [ Http.header "Accept-Language" (Locale.toCode locale), Http.header "Idempotency-Key" key ]
        , url = "/api" ++ path
        , body = Maybe.map Http.jsonBody body |> Maybe.withDefault Http.emptyBody
        , expect = expect decoder toMsg
        , timeout = Just 20000
        , tracker = Nothing
        }


expect : D.Decoder a -> (Result Failure a -> msg) -> Http.Expect msg
expect decoder toMsg =
    Http.expectStringResponse toMsg
        (\response ->
            case response of
                Http.GoodStatus_ _ body ->
                    D.decodeString decoder
                        (if String.isEmpty body then
                            "null"

                         else
                            body
                        )
                        |> Result.mapError (\error -> Failure 200 "decode" (D.errorToString error) Dict.empty Nothing)

                Http.BadStatus_ meta body ->
                    Err (D.decodeString (failureDecoder meta.statusCode) body |> Result.withDefault (Failure meta.statusCode "" "" Dict.empty Nothing))

                Http.Timeout_ ->
                    Err (Failure -1 "timeout" "" Dict.empty Nothing)

                Http.NetworkError_ ->
                    Err (Failure 0 "network" "" Dict.empty Nothing)

                Http.BadUrl_ _ ->
                    Err (Failure 0 "network" "" Dict.empty Nothing)
        )


failureDecoder : Int -> D.Decoder Failure
failureDecoder status =
    D.map4 (Failure status)
        (D.oneOf [ D.field "code" D.string, D.succeed "" ])
        (D.oneOf [ D.field "message" D.string, D.succeed "" ])
        (D.oneOf [ D.field "fields" (D.dict D.string), D.succeed Dict.empty ])
        (D.maybe (D.field "current" D.value))


{-| A 401 while signed in ends the session in the client too.
-}
endsSession : Failure -> Bool
endsSession failure =
    failure.status == 401 && failure.code /= "badCredentials"


{-| An answer into a `Remote` that keeps its old data while refreshing. A 401 is not an answer to show:
the second value says the session ended.
-}
settle : Remote.Remote a -> Result Failure a -> ( Remote.Remote a, Bool )
settle remote result =
    case result of
        Ok value ->
            ( Remote.settle remote (Ok value), False )

        Err failure ->
            if endsSession failure then
                ( remote, True )

            else
                ( Remote.settle remote (Err (toProblem failure)), False )


{-| What the server says is wrong: about a field when it names one, since "Some fields need attention." says nothing
where there is no form.
-}
sentence : Failure -> String
sentence failure =
    Dict.values failure.fields |> List.head |> Maybe.withDefault failure.message


{-| What a person reads when a request failed: the server's sentence. Its code (`notYourTeam`) is for the program and
stays out of the problem, since every component draws the code it holds.
-}
toProblem : Failure -> Remote.Problem
toProblem failure =
    let
        kind =
            if failure.status == 0 then
                Remote.network

            else if failure.status == -1 then
                Remote.timeout

            else if failure.status == 401 then
                Remote.unauthorized

            else if failure.status == 403 then
                Remote.forbidden

            else if failure.status == 404 then
                Remote.notFound

            else if failure.status == 409 then
                Remote.conflict

            else if failure.status == 422 then
                Remote.validation

            else if failure.status == 429 then
                Remote.tooManyRequests

            else if failure.status >= 500 then
                Remote.server

            else
                Remote.unknown

        problem =
            Remote.problem kind
    in
    if String.isEmpty (sentence failure) then
        problem

    else
        Remote.withDetail (sentence failure) problem


{-| 422 with fields is `Rejected`, one entry per field; 422 without fields puts the message on no
field; anything else is a failure of the whole save.
-}
toSubmission : Failure -> Submission.Error
toSubmission failure =
    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
        Submission.Rejected (List.map (\( field, message ) -> { field = field, message = message }) (Dict.toList failure.fields))

    else if failure.status == 422 then
        Submission.Rejected [ { field = "", message = failure.message } ]

    else
        Submission.Failed (toProblem failure)



-- LISTS


{-| The question of a `ServerList` as the server reads it (COMMON 1.12): `page`, `pageSize`, `sort`, `dir`,
`q`, and the whole filter as one `rule=` JSON parameter (plan 6.2). Pulse writes no named filter
parameter. The page's own parameters (`ServerList.params`) go out as they are.
-}
listUrl : String -> ServerList.Request -> String
listUrl path request =
    let
        sort =
            case request.query.sort of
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
    in
    path
        ++ Url.Builder.toQuery
            (List.concat
                [ [ Url.Builder.int "page" (request.offset // max 1 request.limit + 1)
                  , Url.Builder.int "pageSize" request.limit
                  ]
                , sort
                , if String.isEmpty request.query.search then
                    []

                  else
                    [ Url.Builder.string "q" request.query.search ]
                , if Rule.isEmpty request.rule then
                    []

                  else
                    [ Url.Builder.string "rule" (E.encode 0 (Rule.encode request.rule)) ]
                , List.map (\( name, value ) -> Url.Builder.string name value) request.params
                ]
            )
