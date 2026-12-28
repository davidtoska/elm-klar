module Api exposing
    ( AclRule
    , GoogleImport
    , Session
    , User
    , Write
    , aclDelete
    , aclInsert
    , aclList
    , calendarBody
    , calendarList
    , calendarsUrl
    , config
    , connection
    , connectionWrite
    , connectionWriteAnew
    , createCalendar
    , createCalendarOnce
    , deleteCalendar
    , deleteEvent
    , demoLogin
    , eventById
    , events
    , fromGoogle
    , get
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
    , serverText
    , session
    , unsubscribe
    , workplace
    , workplaceWrite
    , workplaceWriteAnew
    , write
    , writeAnew
    , writeUndoable
    )

{-| The requests of the calendar. Everything under `/calendar/v3` has the paths
and the JSON of the Google Calendar API v3, so the same requests work against
`https://www.googleapis.com` with an access token; `/auth`, `/api/workplace`, `/api/connections`,
`/api/collaboration` and `/api/import` have the errors of that API too. The other routes under `/api` answer as
klar-go does: `get`, `write` and `writeAnew`. `Transport` sends, and `Klar.Api` reads every answer.
-}

import Gcal exposing (AccessRole, CalendarEntry, Event)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Date as Date exposing (Date)
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Problem)
import Klar.Rule exposing (Rule)
import Klar.ServerList as ServerList
import Task exposing (Task)
import Transport
import Url
import Url.Builder as Builder


workplace : String -> String -> Maybe Encode.Value -> Decoder a -> (Result Problem a -> msg) -> Cmd msg
workplace method path body decoder toMsg =
    request { method = method, url = "/api/workplace" ++ path, body = body } toMsg decoder


{-| A workplace write (POST): Save pressed again after a lost reply is answered with the first
reply, not done twice.
-}
workplaceWrite : String -> Encode.Value -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
workplaceWrite path =
    create ("/api/workplace" ++ path)


{-| The same for one that sets what a person is: each press is new, and the server looks first.
-}
workplaceWriteAnew : String -> Encode.Value -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
workplaceWriteAnew path =
    createAnew ("/api/workplace" ++ path)


{-| A connections or collaboration write (POST), as `workplaceWrite`.
-}
connectionWrite : String -> Encode.Value -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
connectionWrite path =
    create ("/api/" ++ path)


{-| One that sets how things shall be (connected or not, everything read, an invitation that waits): the
server looks first whether they are so, and each press is new.
-}
connectionWriteAnew : String -> Encode.Value -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
connectionWriteAnew path =
    createAnew ("/api/" ++ path)


connection : String -> String -> Maybe Encode.Value -> Decoder a -> (Result Problem a -> msg) -> Cmd msg
connection method path body decoder toMsg =
    request { method = method, url = "/api/" ++ path, body = body } toMsg decoder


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


{-| A Google error (`{ "error": { "code", "message" } }`) in the form `Klar.Api` reads: its words are
the explanation of the problem.
-}
fromGoogle : KlarApi.Answer -> KlarApi.Answer
fromGoogle answer =
    case answer of
        KlarApi.Answered status text ->
            case Decode.decodeString (Decode.at [ "error", "message" ] Decode.string) text of
                Ok words ->
                    KlarApi.Answered status (Encode.encode 0 (Encode.object [ ( "message", Encode.string words ) ]))

                Err _ ->
                    answer

        _ ->
            answer


{-| The text to show for a problem: the server's own message when it gave one.
-}
message : Locale.Locale -> Problem -> String
message l problem =
    Remote.detail l problem
        |> Maybe.withDefault (Remote.title l problem)


{-| The server's own words about a refusal, for a page that has better ones when there are none.
-}
serverText : Problem -> Maybe String
serverText problem =
    Remote.extension "message" Decode.string problem
        |> Maybe.map String.trim
        |> Maybe.andThen
            (\text ->
                if text == "" then
                    Nothing

                else
                    Just text
            )


{-| A request to a Google-shaped route.
-}
old : { method : String, url : String, body : Maybe Encode.Value } -> Decoder a -> KlarApi.Request (Result Problem a)
old r decoder =
    { method = r.method, url = r.url, headers = [], body = r.body, read = fromGoogle >> KlarApi.read decoder }


request : { method : String, url : String, body : Maybe Encode.Value } -> (Result Problem a -> msg) -> Decoder a -> Cmd msg
request r toMsg decoder =
    Transport.sendOld (old r decoder) toMsg


getOld : String -> (Result Problem a -> msg) -> Decoder a -> Cmd msg
getOld url =
    request { method = "GET", url = url, body = Nothing }


send : String -> String -> Encode.Value -> (Result Problem a -> msg) -> Decoder a -> Cmd msg
send method url body =
    request { method = method, url = url, body = Just body }


{-| A create (POST) the user may send again, with its `Idempotency-Key`: the answer is a `Reply` for
`KlarApi.settle`.
-}
create : String -> Encode.Value -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
create url body decoder toMsg keys =
    KlarApi.write { method = "POST", url = url, body = Just body } decoder keys
        |> Tuple.mapSecond (\r -> sendOldWrite r toMsg)


createAnew : String -> Encode.Value -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
createAnew url body decoder toMsg keys =
    KlarApi.writeAnew { method = "POST", url = url, body = Just body } decoder keys
        |> Tuple.mapSecond (\r -> sendOldWrite r toMsg)


sendOldWrite : KlarApi.Request answer -> (answer -> msg) -> Cmd msg
sendOldWrite r =
    Transport.sendOld { method = r.method, url = r.url, headers = r.headers, body = r.body, read = fromGoogle >> r.read }


remove : String -> (Result Problem () -> msg) -> Cmd msg
remove url toMsg =
    request { method = "DELETE", url = url, body = Nothing } toMsg (Decode.succeed ())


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
    getOld "/config.json"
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
    getOld "/auth/me" toMsg userDecoder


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
    getOld "/api/users" toMsg (Decode.field "items" (Decode.list userDecoder))



-- CALENDARS


calendarList : (Result Problem (List CalendarEntry) -> msg) -> Cmd msg
calendarList toMsg =
    getOld "/calendar/v3/users/me/calendarList" toMsg (Decode.field "items" (Decode.list Gcal.calendarEntryDecoder))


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
createCalendarOnce : { summary : String, description : String, timeZone : String } -> (KlarApi.Reply String -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
createCalendarOnce r =
    create calendarsUrl (calendarBody r) (Decode.field "id" Decode.string)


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
    getOld (calendarUrl id [ "acl" ] []) toMsg (Decode.field "items" (Decode.list aclDecoder))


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
    getOld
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


{-| Adds an event. Save pressed again after a lost reply does not add it twice.
-}
insertEvent : String -> String -> Event -> (KlarApi.Reply Event -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
insertEvent calendarId zone event =
    create (calendarUrl calendarId [ "events" ] [ Builder.string "timeZone" zone ]) (Gcal.encodeEvent event) Gcal.eventDecoder


{-| `events.get`: one event with everything the person may read of it.
-}
eventById : String -> String -> String -> (Result Problem Event -> msg) -> Cmd msg
eventById calendarId eventId zone toMsg =
    getOld (calendarUrl calendarId [ "events", eventId ] [ Builder.string "timeZone" zone ]) toMsg Gcal.eventDecoder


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
    old { method = "POST", url = calendarUrl calendarId [ "events", "import" ] [], body = Just (Gcal.encodeEvent event) } (Decode.succeed ())
        |> Transport.sendTask



-- GOOGLE


{-| Sends the events of a Google calendar to the server, which makes a new
calendar of them.
-}
googleImport : CalendarEntry -> List Encode.Value -> Task Problem GoogleImport
googleImport source items =
    old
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
        }
        (Decode.map4 GoogleImport
            (Decode.field "calendarId" Decode.string)
            (Decode.field "summary" Decode.string)
            (Decode.field "imported" Decode.int)
            (Decode.field "skipped" Decode.int)
        )
        |> Transport.sendTask



-- THE NEW ROUTES (COMMON 1.11): problem JSON, idempotent writes, lists


get : String -> Decoder a -> (Result Problem a -> msg) -> Cmd msg
get url decoder =
    Transport.send (KlarApi.get url decoder)


{-| One change, as the module of its route describes it; the page sends it with its own `Keys`.
-}
type alias Write a =
    { method : String, path : String, body : Encode.Value, decoder : Decoder a }


{-| For what adds something, or sends a record with its version: pressed again after a lost answer it is
the same write to the server. The answer is a `Reply` for `KlarApi.settle`.
-}
write : Write a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
write w toMsg keys =
    KlarApi.write { method = w.method, url = w.path, body = Just w.body } w.decoder keys
        |> Tuple.mapSecond (\r -> Transport.send r toMsg)


{-| `write` of an event: the message also gets the `Idempotency-Key` it went with, which Undo names
(`undoOf`) to take the write back.
-}
writeUndoable : Write a -> (String -> KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
writeUndoable w toMsg keys =
    KlarApi.write { method = w.method, url = w.path, body = Just w.body } w.decoder keys
        |> Tuple.mapSecond
            (\r ->
                Transport.send r
                    (toMsg (r.headers |> List.filter (\( name, _ ) -> name == "Idempotency-Key") |> List.map Tuple.second |> List.head |> Maybe.withDefault ""))
            )


{-| For a press that sets how things shall be: each one is new, and the server looks first whether they are so.
-}
writeAnew : Write a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
writeAnew w toMsg keys =
    KlarApi.writeAnew { method = w.method, url = w.path, body = Just w.body } w.decoder keys
        |> Tuple.mapSecond (\r -> Transport.send r toMsg)


{-| The address of one page of a server list, from the list's own request; `filters` makes the parameters
of the filter bar's rule.
-}
listUrl : String -> (Rule -> List ( String, String )) -> ServerList.Request -> String
listUrl path filters r =
    Builder.relative [ "api", path ]
        (KlarApi.listParams (filters >> List.filter (\( _, value ) -> value /= "") >> List.map (\( name, value ) -> Builder.string name value)) r)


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


session : (Result Problem Session -> msg) -> Cmd msg
session toMsg =
    get "api/session"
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
putPreferences : Encode.Value -> Write ()
putPreferences preferences =
    { method = "PUT", path = "api/preferences", body = preferences, decoder = Decode.succeed () }
