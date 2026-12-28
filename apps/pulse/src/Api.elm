module Api exposing
    ( DemoUser
    , ServiceName
    , Session
    , Team
    , User
    , UserTeam
    , ZoneStep
    , demoUsersDecoder
    , encodeMoment
    , explain
    , get
    , listUrl
    , moment
    , seen
    , seenRows
    , send
    , sendAnew
    , sessionDecoder
    , settle
    , withKey
    )

{-| What the areas share at the HTTP boundary (COMMON 1.11). `Klar.Api` makes every request, reads every answer into a
`Remote.Problem` and keeps the `Idempotency-Key`s; `Transport` sends. Here are the paths under `/api`, the session and
its decoders, and how a problem is told. Moments are Unix milliseconds (`moment`).
-}

import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Time
import Transport
import Url.Builder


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


get : Locale -> String -> D.Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get locale path decoder toMsg =
    Transport.send locale (KlarApi.get ("/api" ++ path) decoder) toMsg


{-| A write. Its Idempotency-Key comes from the `Keys` of the page, which the message gives back with `KlarApi.settle`:
the same change sent again after a lost answer has the same key.
-}
send : Locale -> String -> String -> Maybe E.Value -> D.Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
send locale method path body decoder toMsg keys =
    KlarApi.write { method = method, url = "/api" ++ path, body = body } decoder keys
        |> Tuple.mapSecond (\request -> Transport.send locale request toMsg)


{-| A write that sets a state and is harmless to do twice (a star, a comment that is settled): every press has a new key. With
`send` a star set again later would be taken for the first one, whose answer was lost, and the server would do nothing.
-}
sendAnew : Locale -> String -> String -> Maybe E.Value -> D.Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
sendAnew locale method path body decoder toMsg keys =
    KlarApi.writeAnew { method = method, url = "/api" ++ path, body = body } decoder keys
        |> Tuple.mapSecond (\request -> Transport.send locale request toMsg)


{-| A POST whose key was made beforehand (`KlarApi.newKey`) and is kept with what is sent.
-}
withKey : String -> String -> E.Value -> KlarApi.Request (Result Remote.Problem ())
withKey key path body =
    { method = "POST", url = "/api" ++ path, headers = [ ( "Idempotency-Key", key ) ], body = Just body, read = KlarApi.read (D.succeed ()) }


{-| What the person looked at when they pressed, for a change that can be wanted again later in the same words: acknowledge,
opened again by an alert, acknowledge. The server does not read it. It makes the second press another request than the
first, whose answer may have been lost, while a press on the same as before is that request again. Where each press that is
carried out pages somebody, the page keeps what was seen at the first press for the retry (`Page.Incident.Actions`).
-}
seen : String -> ( String, E.Value )
seen what =
    ( "seen", E.string what )


{-| `seen` for a change of many: the total of the list and the rows on the screen, each with what counts its changes.
-}
seenRows : Maybe Int -> List ( Int, Int ) -> ( String, E.Value )
seenRows total rows =
    (Maybe.withDefault 0 total |> String.fromInt)
        :: List.map (\( id, version ) -> String.fromInt id ++ ":" ++ String.fromInt version) rows
        |> String.join " "
        |> seen


{-| An answer into a `Remote` that keeps its old data while refreshing. The end of the session is not an answer to show:
the second value says that it ended.
-}
settle : Remote.Remote a -> Result Remote.Problem a -> ( Remote.Remote a, Bool )
settle remote result =
    case result of
        Ok value ->
            ( Remote.settle remote (Ok value), False )

        Err problem ->
            if KlarApi.sessionEnded problem then
                ( remote, True )

            else
                ( Remote.settle remote (Err problem), False )


{-| The sentence for a problem that is told on its own, outside a form: what the server says is wrong (about a field when it
names one), or what happened when it said nothing. The code never reaches the screen.
-}
explain : Locale -> Remote.Problem -> String
explain locale problem =
    Remote.detail locale problem |> Maybe.withDefault (Remote.title locale problem)



-- LISTS


{-| The question of a `ServerList` as the server reads it (COMMON 1.12): `KlarApi.listParams`, with the whole filter as one
`rule=` JSON parameter (plan 6.2). Pulse writes no named filter parameter.
-}
listUrl : String -> ServerList.Request -> String
listUrl path request =
    path ++ Url.Builder.toQuery (KlarApi.listParams ruleParam request)


ruleParam : Rule.Rule -> List Url.Builder.QueryParameter
ruleParam rule =
    if Rule.isEmpty rule then
        []

    else
        [ Url.Builder.string "rule" (E.encode 0 (Rule.encode rule)) ]
