module Api.OnCallEdit exposing
    ( Gap
    , Layer
    , Level
    , PolicyDetail
    , PolicyDraft
    , ScheduleDetail
    , ScheduleDraft
    , fetchPolicy
    , fetchSchedule
    , policyDecoder
    , savePolicy
    , saveSchedule
    , scheduleDecoder
    )

{-| What the rotation editor and the policy editor read and write (screen 24). A layer's rule travels as an RRULE; the
server derives the period from it.
-}

import Api
import Api.OnCall exposing (Person)
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Time


type alias Layer =
    { name : String
    , rrule : String
    , handoffMinute : Int
    , startsOn : String
    , endsOn : Maybe String
    , restrictFrom : Maybe Int
    , restrictTo : Maybe Int
    , members : List Person
    }


type alias Gap =
    { startsAt : Time.Posix, endsAt : Time.Posix }


type alias ScheduleDetail =
    { id : Int
    , name : String
    , teamId : Int
    , teamName : String
    , timeZone : String
    , description : String
    , version : Int
    , layers : List Layer
    , warnings : List Gap
    }


type alias ScheduleDraft =
    { name : String
    , teamId : Int
    , timeZone : String
    , description : String
    , layers :
        List
            { name : String
            , rrule : String
            , handoffMinute : Int
            , startsOn : String
            , endsOn : Maybe String
            , restrictFrom : Maybe Int
            , restrictTo : Maybe Int
            , members : List Int
            }
    , version : Int
    }


andMap : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
andMap =
    D.map2 (|>)


personDecoder : D.Decoder Person
personDecoder =
    D.map2 Person (D.field "id" D.int) (D.field "name" D.string)


layerDecoder : D.Decoder Layer
layerDecoder =
    D.map8 Layer
        (D.field "name" D.string)
        (D.field "rrule" D.string)
        (D.field "handoffMinute" D.int)
        (D.field "startsOn" D.string)
        (D.field "endsOn" (D.nullable D.string))
        (D.field "restrictFrom" (D.nullable D.int))
        (D.field "restrictTo" (D.nullable D.int))
        (D.field "members" (D.list personDecoder))


scheduleDecoder : D.Decoder ScheduleDetail
scheduleDecoder =
    D.succeed ScheduleDetail
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "teamId" D.int)
        |> andMap (D.field "teamName" D.string)
        |> andMap (D.field "timeZone" D.string)
        |> andMap (D.field "description" D.string)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "layers" (D.list layerDecoder))
        |> andMap (D.field "warnings" (D.list (D.map2 Gap (D.field "startsAt" Api.moment) (D.field "endsAt" Api.moment))))


fetchSchedule : Locale -> Int -> (Result Remote.Problem ScheduleDetail -> msg) -> Cmd msg
fetchSchedule l id toMsg =
    Api.get l ("/schedules/" ++ String.fromInt id) scheduleDecoder toMsg


nullable : (a -> E.Value) -> Maybe a -> E.Value
nullable encode value =
    Maybe.map encode value |> Maybe.withDefault E.null


{-| Creates the schedule, or replaces the one with this id.
-}
saveSchedule : Locale -> Maybe Int -> ScheduleDraft -> (KlarApi.Reply ScheduleDetail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
saveSchedule l editing d toMsg =
    let
        layer x =
            E.object
                [ ( "name", E.string x.name )
                , ( "rrule", E.string x.rrule )
                , ( "handoffMinute", E.int x.handoffMinute )
                , ( "startsOn", E.string x.startsOn )
                , ( "endsOn", nullable E.string x.endsOn )
                , ( "restrictFrom", nullable E.int x.restrictFrom )
                , ( "restrictTo", nullable E.int x.restrictTo )
                , ( "members", E.list E.int x.members )
                ]
    in
    send l
        "/schedules"
        editing
        (E.object
            [ ( "name", E.string d.name )
            , ( "teamId", E.int d.teamId )
            , ( "timeZone", E.string d.timeZone )
            , ( "description", E.string d.description )
            , ( "layers", E.list layer d.layers )
            , ( "version", E.int d.version )
            ]
        )
        scheduleDecoder
        toMsg


send : Locale -> String -> Maybe Int -> E.Value -> D.Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
send l path editing body decoder toMsg =
    case editing of
        Just id ->
            Api.send l "PUT" (path ++ "/" ++ String.fromInt id) (Just body) decoder toMsg

        Nothing ->
            Api.send l "POST" path (Just body) decoder toMsg



-- POLICIES


type alias Level =
    { delayMinutes : Int, scheduleId : Maybe Int, userId : Maybe Int }


type alias PolicyDetail =
    { id : Int
    , name : String
    , teamId : Int
    , teamName : String
    , repeat : Int
    , version : Int
    , services : Int
    , levels : List Level
    }


type alias PolicyDraft =
    { name : String, teamId : Int, repeat : Int, levels : List Level, version : Int }


policyDecoder : D.Decoder PolicyDetail
policyDecoder =
    D.map8 PolicyDetail
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "teamId" D.int)
        (D.field "teamName" D.string)
        (D.field "repeat" D.int)
        (D.field "version" D.int)
        (D.field "services" D.int)
        (D.field "levels"
            (D.list
                (D.map3 Level
                    (D.field "delayMinutes" D.int)
                    (D.field "scheduleId" (D.nullable D.int))
                    (D.field "userId" (D.nullable D.int))
                )
            )
        )


fetchPolicy : Locale -> Int -> (Result Remote.Problem PolicyDetail -> msg) -> Cmd msg
fetchPolicy l id toMsg =
    Api.get l ("/policies/" ++ String.fromInt id) policyDecoder toMsg


savePolicy : Locale -> Maybe Int -> PolicyDraft -> (KlarApi.Reply PolicyDetail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
savePolicy l editing d toMsg =
    let
        level x =
            E.object
                [ ( "delayMinutes", E.int x.delayMinutes )
                , ( "targetKind"
                  , E.string
                        (if x.userId == Nothing then
                            "schedule"

                         else
                            "user"
                        )
                  )
                , ( "scheduleId", nullable E.int x.scheduleId )
                , ( "userId", nullable E.int x.userId )
                ]
    in
    send l
        "/policies"
        editing
        (E.object
            [ ( "name", E.string d.name )
            , ( "teamId", E.int d.teamId )
            , ( "repeat", E.int d.repeat )
            , ( "levels", E.list level d.levels )
            , ( "version", E.int d.version )
            ]
        )
        policyDecoder
        toMsg
