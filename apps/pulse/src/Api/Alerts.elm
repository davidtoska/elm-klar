module Api.Alerts exposing
    ( Event
    , Preview
    , PreviewQuery
    , RuleBody
    , RuleDetail
    , RuleRow
    , RuleState
    , Silence
    , SilenceDraft
    , deleteRule
    , endSilence
    , eventDecoder
    , preview
    , previewBody
    , previewDecoder
    , ruleDetailDecoder
    , ruleRowDecoder
    , saveRule
    , saveSilence
    , setEnabled
    , silenceDecoder
    , silenceFor
    , updateSilence
    )

{-| Alert rules, their states and events, and silences, as the server sends them (plan 3.1, 6.1).
-}

import Api
import Api.Catalogue exposing (TeamRef)
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Rule as Rule exposing (Rule)
import Time
import Transport


type alias RuleRow =
    { id : Int
    , name : String
    , description : String
    , team : TeamRef
    , level : String
    , scope : Rule
    , condition : Rule
    , agg : String
    , windowMinutes : Int
    , forMinutes : Int
    , recoverMinutes : Int
    , noData : String
    , action : String
    , incidentSeverity : Maybe String
    , runbookMd : String
    , enabled : Bool
    , version : Int
    , createdBy : String
    , updatedAt : Time.Posix
    , firing : Int
    , pending : Int
    , services : Int
    }


type alias RuleState =
    { serviceKey : String, serviceName : String, state : String, since : Time.Posix }


type alias RuleDetail =
    { row : RuleRow
    , states : List RuleState
    , measured : String
    , trail : List { id : Int, at : Time.Posix, userName : String, action : String, summary : String, changes : List Change }
    }


type alias Change =
    { field : String, from : String, to : String }


type alias Event =
    { id : Int
    , serviceKey : String
    , serviceName : String
    , from : String
    , to : String
    , at : Time.Posix
    , incidentId : Maybe Int
    }


type alias Silence =
    { id : Int
    , name : String
    , scope : Rule
    , ruleId : Maybe Int
    , ruleName : String
    , startsAt : Time.Posix
    , endsAt : Time.Posix
    , reason : String
    , onStatusPage : Bool
    , createdBy : String
    , version : Int
    , state : String
    , services : Int
    }


type alias SilenceDraft =
    { name : String
    , scope : Rule
    , startsAt : Time.Posix
    , endsAt : Time.Posix
    , reason : String
    , onStatusPage : Bool
    , ruleId : Maybe Int
    }


andMap : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
andMap value fn =
    D.map2 (\f v -> f v) fn value


ruleRowDecoder : D.Decoder RuleRow
ruleRowDecoder =
    D.succeed RuleRow
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "description" D.string)
        |> andMap (D.field "team" teamDecoder)
        |> andMap (D.field "level" D.string)
        |> andMap (D.field "scope" Rule.decoder)
        |> andMap (D.field "condition" Rule.decoder)
        |> andMap (D.field "agg" D.string)
        |> andMap (D.field "windowMinutes" D.int)
        |> andMap (D.field "forMinutes" D.int)
        |> andMap (D.field "recoverMinutes" D.int)
        |> andMap (D.field "noData" D.string)
        |> andMap (D.field "action" D.string)
        |> andMap (D.field "incidentSeverity" (D.nullable D.string))
        |> andMap (D.field "runbookMd" D.string)
        |> andMap (D.field "enabled" D.bool)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "createdBy" D.string)
        |> andMap (D.field "updatedAt" Api.moment)
        |> andMap (D.field "firing" D.int)
        |> andMap (D.field "pending" D.int)
        |> andMap (D.field "services" D.int)


teamDecoder : D.Decoder TeamRef
teamDecoder =
    D.map4 TeamRef (D.field "id" D.int) (D.field "key" D.string) (D.field "name" D.string) (D.field "colorHex" D.string)


ruleDetailDecoder : D.Decoder RuleDetail
ruleDetailDecoder =
    D.map4 RuleDetail
        ruleRowDecoder
        (D.field "states"
            (D.list
                (D.map4 RuleState
                    (D.field "serviceKey" D.string)
                    (D.field "serviceName" D.string)
                    (D.field "state" D.string)
                    (D.field "since" Api.moment)
                )
            )
        )
        (D.field "measured" D.string)
        (D.field "trail"
            (D.list
                (D.map6 (\id at userName action summary changes -> { id = id, at = at, userName = userName, action = action, summary = summary, changes = changes })
                    (D.field "id" D.int)
                    (D.field "at" Api.moment)
                    (D.field "userName" D.string)
                    (D.field "action" D.string)
                    (D.field "summary" D.string)
                    (D.oneOf [ D.at [ "detail", "changes" ] (D.list changeDecoder), D.succeed [] ])
                )
            )
        )


changeDecoder : D.Decoder Change
changeDecoder =
    D.map3 Change (D.field "field" D.string) (D.field "from" shown) (D.field "to" shown)


shown : D.Decoder String
shown =
    D.oneOf [ D.string, D.map String.fromInt D.int, D.map String.fromFloat D.float, D.map boolText D.bool, D.succeed "" ]


boolText : Bool -> String
boolText b =
    if b then
        "true"

    else
        "false"


eventDecoder : D.Decoder Event
eventDecoder =
    D.map7 Event
        (D.field "id" D.int)
        (D.field "serviceKey" D.string)
        (D.field "serviceName" D.string)
        (D.field "from" D.string)
        (D.field "to" D.string)
        (D.field "at" Api.moment)
        (D.field "incidentId" (D.nullable D.int))


silenceDecoder : D.Decoder Silence
silenceDecoder =
    D.succeed Silence
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "scope" Rule.decoder)
        |> andMap (D.field "ruleId" (D.nullable D.int))
        |> andMap (D.field "ruleName" D.string)
        |> andMap (D.field "startsAt" Api.moment)
        |> andMap (D.field "endsAt" Api.moment)
        |> andMap (D.field "reason" D.string)
        |> andMap (D.field "onStatusPage" D.bool)
        |> andMap (D.field "createdBy" D.string)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "state" D.string)
        |> andMap (D.field "services" D.int)



-- WRITES


setEnabled : Locale -> RuleRow -> Bool -> (KlarApi.Reply RuleRow -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
setEnabled locale row on toMsg =
    Api.send locale
        "PATCH"
        ("/alert-rules/" ++ String.fromInt row.id ++ "/enabled")
        (Just (E.object [ ( "enabled", E.bool on ), ( "version", E.int row.version ) ]))
        ruleRowDecoder
        toMsg


saveSilence : Locale -> SilenceDraft -> (KlarApi.Reply Silence -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
saveSilence locale draft toMsg =
    Api.send locale "POST" "/silences" (Just (silenceBody draft [])) silenceDecoder toMsg


{-| A silence from now on. The server's clock says when that is: a start taken here would make a second press, after a lost
answer, another silence. `event` is the alert that is silenced; the next time it fires it is another.
-}
silenceFor : Locale -> { name : String, scope : Rule, ruleId : Maybe Int, minutes : Int, event : Int } -> (KlarApi.Reply Silence -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
silenceFor locale wanted toMsg =
    Api.send locale
        "POST"
        "/silences"
        (Just
            (E.object
                [ ( "name", E.string wanted.name )
                , ( "scope", Rule.encode wanted.scope )
                , ( "ruleId", Maybe.withDefault E.null (Maybe.map E.int wanted.ruleId) )
                , ( "minutes", E.int wanted.minutes )
                , Api.seen (String.fromInt wanted.event)
                ]
            )
        )
        silenceDecoder
        toMsg


{-| PUT /silences/:id with the version the form was opened on; a stale version is a 409 conflict.
-}
updateSilence : Locale -> Silence -> SilenceDraft -> (KlarApi.Reply Silence -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
updateSilence locale old draft toMsg =
    Api.send locale
        "PUT"
        ("/silences/" ++ String.fromInt old.id)
        (Just (silenceBody draft [ ( "version", E.int old.version ) ]))
        silenceDecoder
        toMsg


silenceBody : SilenceDraft -> List ( String, E.Value ) -> E.Value
silenceBody draft extra =
    E.object
        ([ ( "name", E.string draft.name )
         , ( "scope", Rule.encode draft.scope )
         , ( "ruleId", Maybe.withDefault E.null (Maybe.map E.int draft.ruleId) )
         , ( "startsAt", Api.encodeMoment draft.startsAt )
         , ( "endsAt", Api.encodeMoment draft.endsAt )
         , ( "reason", E.string draft.reason )
         , ( "onStatusPage", E.bool draft.onStatusPage )
         ]
            ++ extra
        )



-- THE RULE EDITOR


{-| What the rule editor sends: `POST /alert-rules` (no version) or `PUT /alert-rules/:id` with one.
-}
type alias RuleBody =
    { name : String
    , description : String
    , teamKey : String
    , level : String
    , scope : Rule
    , condition : Rule
    , agg : String
    , windowMinutes : Int
    , forMinutes : Int
    , recoverMinutes : Int
    , action : String
    , incidentSeverity : Maybe String
    , runbookMd : String
    }


{-| 409 `inUse` while a silence that has not ended names the rule.
-}
deleteRule : Locale -> Int -> (KlarApi.Reply () -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
deleteRule locale id toMsg =
    Api.send locale "DELETE" ("/alert-rules/" ++ String.fromInt id) Nothing (D.succeed ()) toMsg


saveRule : Locale -> Maybe ( Int, Int ) -> RuleBody -> (KlarApi.Reply RuleDetail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
saveRule locale editing b toMsg =
    let
        ( method, path, extra ) =
            case editing of
                Just ( id, version ) ->
                    ( "PUT", "/alert-rules/" ++ String.fromInt id, [ ( "version", E.int version ) ] )

                Nothing ->
                    ( "POST", "/alert-rules", [] )

        body =
            E.object
                ([ ( "name", E.string b.name )
                 , ( "description", E.string b.description )
                 , ( "teamKey", E.string b.teamKey )
                 , ( "level", E.string b.level )
                 , ( "scope", Rule.encode b.scope )
                 , ( "condition", Rule.encode b.condition )
                 , ( "agg", E.string b.agg )
                 , ( "windowMinutes", E.int b.windowMinutes )
                 , ( "forMinutes", E.int b.forMinutes )
                 , ( "recoverMinutes", E.int b.recoverMinutes )
                 , ( "action", E.string b.action )
                 , ( "incidentSeverity", E.string (Maybe.withDefault "" b.incidentSeverity) )
                 , ( "runbookMd", E.string b.runbookMd )
                 ]
                    ++ extra
                )
    in
    Api.send locale method path (Just body) ruleDetailDecoder toMsg


{-| The part of a rule the preview reads (plan 5.3). Two equal queries give the same answer, so the
editor compares them to know whether to ask again.
-}
type alias PreviewQuery =
    { scope : Rule
    , condition : Rule
    , agg : String
    , windowMinutes : Int
    , forMinutes : Int
    , recoverMinutes : Int
    }


type alias Preview =
    { services : Int
    , matchingNow : List { serviceKey : String, serviceName : String }
    , firings : List { serviceKey : String, serviceName : String, from : Time.Posix, to : Maybe Time.Posix }
    , perHour : List Int
    , total : Int
    , since : Time.Posix
    }


previewBody : PreviewQuery -> E.Value
previewBody q =
    E.object
        [ ( "scope", Rule.encode q.scope )
        , ( "condition", Rule.encode q.condition )
        , ( "agg", E.string q.agg )
        , ( "windowMinutes", E.int q.windowMinutes )
        , ( "forMinutes", E.int q.forMinutes )
        , ( "recoverMinutes", E.int q.recoverMinutes )
        ]


previewDecoder : D.Decoder Preview
previewDecoder =
    let
        service =
            D.map2 (\k n -> { serviceKey = k, serviceName = n }) (D.field "serviceKey" D.string) (D.field "serviceName" D.string)

        firing =
            D.map4 (\k n f t -> { serviceKey = k, serviceName = n, from = f, to = t })
                (D.field "serviceKey" D.string)
                (D.field "serviceName" D.string)
                (D.field "from" Api.moment)
                (D.field "to" (D.nullable Api.moment))
    in
    D.map6 Preview
        (D.field "services" D.int)
        (D.field "matchingNow" (D.list service))
        (D.field "firings" (D.list firing))
        (D.field "perHour" (D.list D.int))
        (D.field "total" D.int)
        (D.field "since" Api.moment)


{-| `POST /alert-rules/preview`: a question with a body (the server registers it as a query), so it takes no key.
-}
preview : Locale -> PreviewQuery -> (Result Remote.Problem Preview -> msg) -> Cmd msg
preview locale q toMsg =
    Transport.send locale (KlarApi.query "/api/alert-rules/preview" (previewBody q) previewDecoder) toMsg


endSilence : Locale -> Int -> (KlarApi.Reply Silence -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
endSilence locale id toMsg =
    Api.send locale "POST" ("/silences/" ++ String.fromInt id ++ "/end") Nothing silenceDecoder toMsg
