module Api exposing
    ( AclRule
    , Failure
    , GoogleImport
    , Session
    , User
    , aclDelete
    , aclInsert
    , aclList
    , calendarBody
    , calendarList
    , calendarsUrl
    , call
    , config
    , connection
    , connectionWrite
    , createCalendar
    , createCalendarOnce
    , deleteCalendar
    , deleteEvent
    , demoLogin
    , eventById
    , events
    , googleImport
    , importEvent
    , insertEvent
    , listUrl
    , login
    , logout
    , me
    , message
    , patchCalendar
    , patchEvent
    , patchListEntry
    , people
    , putPreferences
    , register
    , respond
    , session
    , toProblem
    , toSubmission
    , unsubscribe
    , workplace
    , workplaceWrite
    )

{-| The requests of the calendar. Everything under `/calendar/v3` has the paths
and the JSON of the Google Calendar API v3, so the same requests work against
`https://www.googleapis.com` with an access token; `/auth` and `/api` are the
server's own (people, and the import of a whole Google calendar).
-}

import Dict exposing (Dict)
import Gcal exposing (AccessRole, CalendarEntry, Event)
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Problem)
import Klar.ServerList as ServerList
import Klar.Table as Table
import Task exposing (Task)
import Url
import Url.Builder as Builder


workplace : String -> String -> Maybe Encode.Value -> Decoder a -> (Result Problem a -> msg) -> Cmd msg
workplace method path body decoder toMsg =
    request { method = method, url = "/api/workplace" ++ path, body = body, token = Nothing } toMsg decoder


{-| A workplace write (POST) with its `Idempotency-Key` (see WriteKey): Save pressed
again after a lost reply is answered with the first reply, not done twice.
-}
workplaceWrite : String -> String -> Encode.Value -> Decoder a -> (Result Problem a -> msg) -> Cmd msg
workplaceWrite key path body decoder toMsg =
    create key ("/api/workplace" ++ path) body toMsg decoder


{-| A connections or collaboration write (POST) with its `Idempotency-Key` (see WriteKey):
the same write sent again after a lost reply is answered with the first reply.
-}
connectionWrite : String -> String -> Encode.Value -> Decoder a -> (Result Problem a -> msg) -> Cmd msg
connectionWrite key path body decoder toMsg =
    create key ("/api/" ++ path) body toMsg decoder


connection : String -> String -> Maybe Encode.Value -> Decoder a -> (Result Problem a -> msg) -> Cmd msg
connection method path body decoder toMsg =
    request { method = method, url = "/api/" ++ path, body = body, token = Nothing } toMsg decoder


type alias User =
    { name : String
    , email : String
    }


type alias AclRule =
    { id : String
    , role : AccessRole
    , email : String
    }


type alias GoogleImport =
    { calendarId : String
    , summary : String
    , imported : Int
    , skipped : Int
    }



-- PROBLEMS


{-| A code tells who reads a log which fault of the server it was. A refusal has its reason in words, and
the code beside it is noise.
-}
withCode : String -> Remote.Kind -> Problem -> Problem
withCode code kind problem =
    if kind == Remote.server || kind == Remote.unknown then
        Remote.withCode code problem

    else
        problem


{-| A Google error (`{ "error": { "code", "message" } }`) as a `Remote.Problem`
with the message as its detail.
-}
legacyProblem : Int -> String -> Problem
legacyProblem status body =
    let
        kind =
            if status == 401 then
                Remote.unauthorized

            else if status == 403 then
                Remote.forbidden

            else if status == 404 then
                Remote.notFound

            else if status == 409 then
                Remote.conflict

            else if status >= 400 && status < 500 then
                Remote.validation

            else
                Remote.server
    in
    case Decode.decodeString (Decode.at [ "error", "message" ] Decode.string) body of
        Ok text ->
            Remote.problem kind |> Remote.withDetail text |> withCode (String.fromInt status) kind

        Err _ ->
            Remote.problem kind |> withCode (String.fromInt status) kind


{-| The text to show for a problem: the server's own message when it gave one.
-}
message : Locale.Locale -> Problem -> String
message l problem =
    Remote.detail l problem
        |> Maybe.withDefault (Remote.title l problem)


resolve : Decoder a -> Http.Response String -> Result Problem a
resolve decoder response =
    case response of
        Http.GoodStatus_ _ body ->
            if String.isEmpty body then
                Decode.decodeString decoder "null"
                    |> Result.mapError (\_ -> Remote.problem Remote.server |> Remote.withDetail "The answer was empty.")

            else
                Decode.decodeString decoder body
                    |> Result.mapError (\e -> Remote.problem Remote.server |> Remote.withDetail (Decode.errorToString e))

        Http.BadStatus_ meta body ->
            Err (legacyProblem meta.statusCode body)

        Http.NetworkError_ ->
            Err (Remote.problem Remote.network)

        Http.Timeout_ ->
            Err (Remote.problem Remote.timeout)

        Http.BadUrl_ url ->
            Err (Remote.problem Remote.unknown |> Remote.withDetail ("Bad address: " ++ url))


expect : (Result Problem a -> msg) -> Decoder a -> Http.Expect msg
expect toMsg decoder =
    Http.expectStringResponse toMsg (resolve decoder)


request : { method : String, url : String, body : Maybe Encode.Value, token : Maybe String } -> (Result Problem a -> msg) -> Decoder a -> Cmd msg
request r toMsg decoder =
    Http.request
        { method = r.method
        , headers = authorization r.token
        , url = localUrl r.url
        , body = Maybe.map Http.jsonBody r.body |> Maybe.withDefault Http.emptyBody
        , expect = expect toMsg decoder
        , timeout = Just 30000
        , tracker = Nothing
        }


task : { method : String, url : String, body : Maybe Encode.Value, token : Maybe String } -> Decoder a -> Task Problem a
task r decoder =
    Http.task
        { method = r.method
        , headers = authorization r.token
        , url = localUrl r.url
        , body = Maybe.map Http.jsonBody r.body |> Maybe.withDefault Http.emptyBody
        , resolver = Http.stringResolver (resolve decoder)
        , timeout = Just 60000
        }


{-| Resolve local API paths beside the application, so the same client works at
the standalone root and under the showcase's /calendar-app/ mount. Absolute
Google API URLs keep their origin.
-}
localUrl : String -> String
localUrl url =
    if String.startsWith "/" url then
        String.dropLeft 1 url

    else
        url


authorization : Maybe String -> List Http.Header
authorization token =
    case token of
        Just t ->
            [ Http.header "Authorization" ("Bearer " ++ t) ]

        Nothing ->
            []


get : String -> (Result Problem a -> msg) -> Decoder a -> Cmd msg
get url =
    request { method = "GET", url = url, body = Nothing, token = Nothing }


send : String -> String -> Encode.Value -> (Result Problem a -> msg) -> Decoder a -> Cmd msg
send method url body =
    request { method = method, url = url, body = Just body, token = Nothing }


{-| A create (POST) the user may send again, with its `Idempotency-Key` (see WriteKey).
-}
create : String -> String -> Encode.Value -> (Result Problem a -> msg) -> Decoder a -> Cmd msg
create key url body toMsg decoder =
    Http.request
        { method = "POST"
        , headers = Http.header "Idempotency-Key" key :: authorization Nothing
        , url = localUrl url
        , body = Http.jsonBody body
        , expect = expect toMsg decoder
        , timeout = Just 30000
        , tracker = Nothing
        }


remove : String -> (Result Problem () -> msg) -> Cmd msg
remove url toMsg =
    request { method = "DELETE", url = url, body = Nothing, token = Nothing } toMsg (Decode.succeed ())


{-| `/calendar/v3/calendars/<id>/...`, the id percent-encoded (Google ids hold
`@` and `#`).
-}
calendarUrl : String -> List String -> List Builder.QueryParameter -> String
calendarUrl id rest query =
    "/calendar/v3/calendars/" ++ Url.percentEncode id ++ String.concat (List.map (\p -> "/" ++ Url.percentEncode p) rest) ++ Builder.toQuery query



-- PEOPLE


userDecoder : Decoder User
userDecoder =
    Decode.map2 User (Decode.field "name" Decode.string) (Decode.field "email" Decode.string)


{-| The server's settings: the Google client id, and the demo people when it
runs with `--demo`.
-}
config : (Result Problem { googleClientId : String, demo : List User } -> msg) -> Cmd msg
config toMsg =
    get "/config.json"
        toMsg
        (Decode.map3 (\id demo more -> { googleClientId = id, demo = demo ++ more })
            (Decode.field "googleClientId" Decode.string)
            (Decode.oneOf [ Decode.field "demo" (Decode.list userDecoder), Decode.succeed [] ])
            (Decode.oneOf [ Decode.field "demoMore" (Decode.list userDecoder), Decode.succeed [] ])
        )


{-| Signs in as a demo person, without a password (only with `--demo`).
-}
demoLogin : String -> (Result Problem User -> msg) -> Cmd msg
demoLogin email toMsg =
    send "POST" "/auth/demo" (Encode.object [ ( "email", Encode.string email ) ]) toMsg userDecoder


me : (Result Problem User -> msg) -> Cmd msg
me toMsg =
    get "/auth/me" toMsg userDecoder


login : { email : String, password : String } -> (Result Problem User -> msg) -> Cmd msg
login { email, password } toMsg =
    send "POST" "/auth/login" (Encode.object [ ( "email", Encode.string email ), ( "password", Encode.string password ) ]) toMsg userDecoder


register : { name : String, email : String, password : String, timeZone : String } -> (Result Problem User -> msg) -> Cmd msg
register r toMsg =
    send "POST"
        "/auth/register"
        (Encode.object
            [ ( "name", Encode.string r.name )
            , ( "email", Encode.string r.email )
            , ( "password", Encode.string r.password )
            , ( "timeZone", Encode.string r.timeZone )
            ]
        )
        toMsg
        userDecoder


logout : (Result Problem () -> msg) -> Cmd msg
logout toMsg =
    send "POST" "/auth/logout" (Encode.object []) toMsg (Decode.succeed ())


people : (Result Problem (List User) -> msg) -> Cmd msg
people toMsg =
    get "/api/users" toMsg (Decode.field "items" (Decode.list userDecoder))



-- CALENDARS


calendarList : (Result Problem (List CalendarEntry) -> msg) -> Cmd msg
calendarList toMsg =
    get "/calendar/v3/users/me/calendarList" toMsg (Decode.field "items" (Decode.list Gcal.calendarEntryDecoder))


patchListEntry : String -> List ( String, Encode.Value ) -> (Result Problem CalendarEntry -> msg) -> Cmd msg
patchListEntry id fields toMsg =
    send "PATCH" ("/calendar/v3/users/me/calendarList/" ++ Url.percentEncode id) (Encode.object fields) toMsg Gcal.calendarEntryDecoder


unsubscribe : String -> (Result Problem () -> msg) -> Cmd msg
unsubscribe id =
    remove ("/calendar/v3/users/me/calendarList/" ++ Url.percentEncode id)


createCalendar : { summary : String, description : String, timeZone : String } -> (Result Problem String -> msg) -> Cmd msg
createCalendar r toMsg =
    send "POST" calendarsUrl (calendarBody r) toMsg (Decode.field "id" Decode.string)


{-| `createCalendar` with an `Idempotency-Key`: the dialog's Save may be pressed again.
-}
createCalendarOnce : String -> { summary : String, description : String, timeZone : String } -> (Result Problem String -> msg) -> Cmd msg
createCalendarOnce key r toMsg =
    create key calendarsUrl (calendarBody r) toMsg (Decode.field "id" Decode.string)


calendarsUrl : String
calendarsUrl =
    "/calendar/v3/calendars"


calendarBody : { summary : String, description : String, timeZone : String } -> Encode.Value
calendarBody r =
    Encode.object
        [ ( "summary", Encode.string r.summary )
        , ( "description", Encode.string r.description )
        , ( "timeZone", Encode.string r.timeZone )
        ]


{-| `timeZone` is left alone when it is empty.
-}
patchCalendar : String -> { summary : String, description : String, timeZone : String } -> (Result Problem () -> msg) -> Cmd msg
patchCalendar id r toMsg =
    send "PATCH"
        (calendarUrl id [] [])
        (Encode.object
            ([ ( "summary", Encode.string r.summary ), ( "description", Encode.string r.description ) ]
                ++ (if r.timeZone == "" then
                        []

                    else
                        [ ( "timeZone", Encode.string r.timeZone ) ]
                   )
            )
        )
        toMsg
        (Decode.succeed ())


deleteCalendar : String -> (Result Problem () -> msg) -> Cmd msg
deleteCalendar id =
    remove (calendarUrl id [] [])



-- SHARING


aclDecoder : Decoder AclRule
aclDecoder =
    Decode.map3 AclRule
        (Decode.field "id" Decode.string)
        (Decode.field "role" (Decode.map Gcal.accessRoleFromString Decode.string))
        (Decode.oneOf [ Decode.at [ "scope", "value" ] Decode.string, Decode.succeed "" ])


aclList : String -> (Result Problem (List AclRule) -> msg) -> Cmd msg
aclList id toMsg =
    get (calendarUrl id [ "acl" ] []) toMsg (Decode.field "items" (Decode.list aclDecoder))


aclInsert : String -> { email : String, role : AccessRole } -> (Result Problem AclRule -> msg) -> Cmd msg
aclInsert id { email, role } toMsg =
    send "POST"
        (calendarUrl id [ "acl" ] [])
        (Encode.object
            [ ( "role", Encode.string (Gcal.accessRoleToString role) )
            , ( "scope", Encode.object [ ( "type", Encode.string "user" ), ( "value", Encode.string email ) ] )
            ]
        )
        toMsg
        aclDecoder


aclDelete : String -> String -> (Result Problem () -> msg) -> Cmd msg
aclDelete id ruleId =
    remove (calendarUrl id [ "acl", ruleId ] [])



-- EVENTS


{-| The events of a calendar that touch the period, recurring events as their
series (`singleEvents=false`), the times written in `zone`.
-}
events : { calendarId : String, from : Date, to : Date, zone : String } -> (Result Problem (List Event) -> msg) -> Cmd msg
events r toMsg =
    get
        (calendarUrl r.calendarId
            [ "events" ]
            [ Builder.string "timeMin" (Date.toIso (Date.addDays -1 r.from) ++ "T00:00:00Z")
            , Builder.string "timeMax" (Date.toIso (Date.addDays 1 r.to) ++ "T00:00:00Z")
            , Builder.string "timeZone" r.zone
            , Builder.string "singleEvents" "false"
            , Builder.string "maxResults" "2500"
            ]
        )
        toMsg
        (Decode.field "items" (Decode.list Gcal.eventDecoder))


{-| Adds an event; `key` is its `Idempotency-Key`, so Save pressed again after a lost
reply does not add it twice.
-}
insertEvent : String -> String -> String -> Event -> (Result Problem Event -> msg) -> Cmd msg
insertEvent key calendarId zone event toMsg =
    create key (calendarUrl calendarId [ "events" ] [ Builder.string "timeZone" zone ]) (Gcal.encodeEvent event) toMsg Gcal.eventDecoder


{-| `events.get`: one event with everything the person may read of it.
-}
eventById : String -> String -> String -> (Result Problem Event -> msg) -> Cmd msg
eventById calendarId eventId zone toMsg =
    get (calendarUrl calendarId [ "events", eventId ] [ Builder.string "timeZone" zone ]) toMsg Gcal.eventDecoder


patchEvent : String -> String -> String -> Encode.Value -> (Result Problem Event -> msg) -> Cmd msg
patchEvent calendarId eventId zone body toMsg =
    send "PATCH" (calendarUrl calendarId [ "events", eventId ] [ Builder.string "timeZone" zone ]) body toMsg Gcal.eventDecoder


{-| A guest's answer to an invitation: only their own `responseStatus`.
-}
respond : String -> Event -> String -> Gcal.ResponseStatus -> (Result Problem Event -> msg) -> Cmd msg
respond calendarId event email status =
    patchEvent calendarId
        event.id
        ""
        (Encode.object
            [ ( "attendees"
              , Encode.list identity
                    [ Encode.object
                        [ ( "email", Encode.string email )
                        , ( "responseStatus", Encode.string (Gcal.responseToString status) )
                        ]
                    ]
              )
            ]
        )


deleteEvent : String -> String -> (Result Problem () -> msg) -> Cmd msg
deleteEvent calendarId eventId =
    remove (calendarUrl calendarId [ "events", eventId ] [])


{-| `events.import`: adds the event, or updates the one with the same `iCalUID`.
-}
importEvent : String -> Event -> Task Problem ()
importEvent calendarId event =
    task { method = "POST", url = calendarUrl calendarId [ "events", "import" ] [], body = Just (Gcal.encodeEvent event), token = Nothing }
        (Decode.succeed ())



-- GOOGLE


{-| Sends the events of a Google calendar to the server, which makes a new
calendar of them.
-}
googleImport : CalendarEntry -> List Encode.Value -> Task Problem GoogleImport
googleImport source items =
    task
        { method = "POST"
        , url = "/api/import/google"
        , body =
            Just
                (Encode.object
                    [ ( "calendar"
                      , Encode.object
                            [ ( "summary", Encode.string source.summary )
                            , ( "description", Encode.string source.description )
                            , ( "timeZone", Encode.string source.timeZone )
                            , ( "backgroundColor", Encode.string source.backgroundColor )
                            , ( "foregroundColor", Encode.string source.foregroundColor )
                            ]
                      )
                    , ( "items", Encode.list identity items )
                    ]
                )
        , token = Nothing
        }
        (Decode.map4 GoogleImport
            (Decode.field "calendarId" Decode.string)
            (Decode.field "summary" Decode.string)
            (Decode.field "imported" Decode.int)
            (Decode.field "skipped" Decode.int)
        )



-- THE NEW ROUTES (COMMON 1.11): problem JSON, idempotent writes, lists


{-| What went wrong on a new route: the server's own error body when there is one.
Status 0 is no network, -1 a timeout, 200 with code `decode` a body the decoder refused.
-}
type alias Failure =
    { status : Int
    , code : String
    , message : String
    , fields : Dict String String
    , current : String
    }


{-| The Klar problem for a failure, once, at the boundary.
-}
toProblem : Failure -> Problem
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
            Remote.problem kind |> withCode failure.code kind
    in
    if String.isEmpty failure.message then
        problem

    else
        Remote.withDetail failure.message problem


{-| The 422 of a form becomes the Klar submission error with the server's field names;
every other failure is a transport problem.
-}
toSubmission : Failure -> Submission.Error
toSubmission failure =
    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
        Submission.Rejected
            (failure.fields
                |> Dict.toList
                |> List.map (\( field, text ) -> { field = field, message = text })
            )

    else if failure.status == 422 then
        Submission.Rejected [ { field = "", message = failure.message } ]

    else
        Submission.Failed (toProblem failure)


{-| The address of one page of a server list, from the list's own request. The library's
`limit` and `offset` are the server's `pageSize` and 1-based `page`; this is the only place
that maps them.
-}
listUrl : String -> List ( String, String ) -> ServerList.Request -> String
listUrl path filters r =
    let
        sort =
            case r.query.sort of
                ( column, direction ) :: _ ->
                    [ Builder.string "sort" (Table.columnName column)
                    , Builder.string "dir"
                        (if direction == Table.Descending then
                            "desc"

                         else
                            "asc"
                        )
                    ]

                [] ->
                    []

        search =
            if String.isEmpty (String.trim r.query.search) then
                []

            else
                [ Builder.string "q" (String.trim r.query.search) ]
    in
    Builder.absolute [ "api", path ]
        ([ Builder.int "page" (r.offset // max 1 r.limit + 1), Builder.int "pageSize" r.limit ]
            ++ sort
            ++ search
            ++ (filters |> List.filter (\( _, value ) -> value /= "") |> List.map (\( name, value ) -> Builder.string name value))
        )


failureFrom : Int -> String -> Failure
failureFrom status body =
    Decode.decodeString
        (Decode.map4 (\code text fields current -> { status = status, code = code, message = text, fields = fields, current = current })
            (Decode.field "code" Decode.string)
            (Decode.field "message" Decode.string)
            (Decode.oneOf [ Decode.field "fields" (Decode.dict Decode.string), Decode.succeed Dict.empty ])
            (Decode.oneOf [ Decode.field "current" (Decode.value |> Decode.map (Encode.encode 0)), Decode.succeed "" ])
        )
        body
        |> Result.withDefault { status = status, code = "http", message = "", fields = Dict.empty, current = "" }


resolveNew : Decoder a -> Http.Response String -> Result Failure a
resolveNew decoder response =
    case response of
        Http.BadUrl_ url ->
            Err { status = 0, code = "badUrl", message = url, fields = Dict.empty, current = "" }

        Http.Timeout_ ->
            Err { status = -1, code = "timeout", message = "", fields = Dict.empty, current = "" }

        Http.NetworkError_ ->
            Err { status = 0, code = "network", message = "", fields = Dict.empty, current = "" }

        Http.BadStatus_ metadata body ->
            Err (failureFrom metadata.statusCode body)

        Http.GoodStatus_ _ body ->
            -- A 204 has no body.
            Decode.decodeString decoder
                (if String.isEmpty body then
                    "null"

                 else
                    body
                )
                |> Result.mapError (\e -> { status = 200, code = "decode", message = Decode.errorToString e, fields = Dict.empty, current = "" })


{-| One request to a new route. A change carries its `Idempotency-Key`; the address is
relative, so the page works under the showcase's mount.
-}
call : { method : String, path : String, key : Maybe String, body : Maybe Encode.Value } -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
call r decoder toMsg =
    Http.request
        { method = r.method
        , headers = r.key |> Maybe.map (\k -> [ Http.header "Idempotency-Key" k ]) |> Maybe.withDefault []
        , url = localUrl r.path
        , body =
            case r.body of
                Just value ->
                    Http.jsonBody value

                Nothing ->
                    Http.emptyBody
        , expect = Http.expectStringResponse toMsg (resolveNew decoder)
        , timeout = Just 20000
        , tracker = Nothing
        }


{-| What `GET api/session` tells the page after sign-in.
-}
type alias Session =
    { role : String
    , permissions : List String
    , preferences : Decode.Value
    , demoWeek : Maybe String
    , secondZone : String
    , settings : Decode.Value
    , personal : Decode.Value
    }


session : (Result Failure Session -> msg) -> Cmd msg
session toMsg =
    call { method = "GET", path = "api/session", key = Nothing, body = Nothing }
        (Decode.map7 Session
            (Decode.field "role" Decode.string)
            (Decode.field "permissions" (Decode.list Decode.string))
            (Decode.field "preferences" Decode.value)
            (Decode.oneOf [ Decode.field "demoWeek" (Decode.nullable Decode.string), Decode.succeed Nothing ])
            (Decode.oneOf [ Decode.at [ "settings", "secondZone" ] (Decode.nullable Decode.string) |> Decode.map (Maybe.withDefault ""), Decode.succeed "" ])
            (Decode.oneOf [ Decode.field "settings" Decode.value, Decode.succeed Encode.null ])
            Decode.value
        )
        toMsg


{-| `PUT api/preferences` with the object `Settings.encodePreferences` writes.
-}
putPreferences : String -> Encode.Value -> (Result Failure () -> msg) -> Cmd msg
putPreferences key preferences toMsg =
    call { method = "PUT", path = "api/preferences", key = Just key, body = Just preferences }
        (Decode.succeed ())
        toMsg
