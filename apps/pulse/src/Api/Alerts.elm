module Api.Alerts exposing
    ( Event
    , RuleDetail
    , RuleRow
    , RuleState
    , Silence
    , SilenceDraft
    , endSilence
    , eventDecoder
    , ruleDetailDecoder
    , ruleRowDecoder
    , saveSilence
    , setEnabled
    , silenceDecoder
    , updateSilence
    )

{-| Alert rules, their states and events, and silences, as the server sends them (plan 3.1, 6.1).
-}

import Api
import Api.Catalogue exposing (TeamRef)
import Json.Decode as D
import Json.Encode as E
import Klar.Locale exposing (Locale)
import Klar.Rule as Rule exposing (Rule)
import Time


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
    D.map3 RuleDetail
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


setEnabled : Locale -> String -> RuleRow -> Bool -> (Result Api.Failure RuleRow -> msg) -> Cmd msg
setEnabled locale key row on toMsg =
    Api.send locale
        "PATCH"
        ("/alert-rules/" ++ String.fromInt row.id ++ "/enabled")
        key
        (Just (E.object [ ( "enabled", E.bool on ), ( "version", E.int row.version ) ]))
        ruleRowDecoder
        toMsg


saveSilence : Locale -> String -> SilenceDraft -> (Result Api.Failure Silence -> msg) -> Cmd msg
saveSilence locale key draft toMsg =
    Api.send locale "POST" "/silences" key (Just (silenceBody draft [])) silenceDecoder toMsg


{-| PUT /silences/:id with the version the form was opened on; a stale version is a 409 conflict.
-}
updateSilence : Locale -> String -> Silence -> SilenceDraft -> (Result Api.Failure Silence -> msg) -> Cmd msg
updateSilence locale key old draft toMsg =
    Api.send locale
        "PUT"
        ("/silences/" ++ String.fromInt old.id)
        key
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


endSilence : Locale -> String -> Int -> (Result Api.Failure Silence -> msg) -> Cmd msg
endSilence locale key id toMsg =
    Api.send locale "POST" ("/silences/" ++ String.fromInt id ++ "/end") key (Just (E.object [])) silenceDecoder toMsg
