module Api.OnCall exposing
    ( Layer
    , Mine
    , NowItem
    , Override
    , OverrideDraft
    , Person
    , Policy
    , Schedule
    , ScheduleSummary
    , Shifts
    , Span
    , createOverride
    , deleteOverride
    , fetchMine
    , fetchNow
    , fetchPolicies
    , fetchSchedule
    , fetchSchedules
    , fetchShifts
    , overrideDecoder
    , updateOverride
    )

{-| The on-call answers (plan 5.5): who is on call now, the schedules, and a schedule's shifts per
layer with the overrides, the final schedule and its gaps for a range. Moments are Unix milliseconds.
-}

import Api
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Time


type alias Person =
    { id : Int, name : String }


type alias Span =
    { startsAt : Time.Posix
    , endsAt : Time.Posix
    , user : Maybe Person
    , layerName : String
    , overrideId : Maybe Int
    }


type alias Override =
    { id : Int
    , user : Maybe Person
    , startsAt : Time.Posix
    , endsAt : Time.Posix
    , reason : String
    , createdBy : Maybe Person
    , version : Int
    }


type alias NowItem =
    { scheduleId : Int
    , scheduleName : String
    , teamName : String
    , gap : Bool
    , current : Maybe Span
    , next : Maybe Span
    }


type alias ScheduleSummary =
    { id : Int, name : String, teamName : String }


type alias Layer =
    { id : Int, name : String, members : List Person }


type alias Schedule =
    { id : Int
    , name : String
    , teamId : Int
    , teamName : String
    , timeZone : String
    , layers : List Layer
    }


type alias Shifts =
    { from : Time.Posix
    , to : Time.Posix
    , layers : List { id : Int, name : String, shifts : List Span }
    , overrides : List Override
    , final : List Span
    , gaps : List { startsAt : Time.Posix, endsAt : Time.Posix }
    }


type alias OverrideDraft =
    { userId : Int, startsAt : Time.Posix, endsAt : Time.Posix, reason : String, version : Int }


person : D.Decoder Person
person =
    D.map2 Person (D.field "id" D.int) (D.field "name" D.string)


span : D.Decoder Span
span =
    D.map5 Span
        (D.field "startsAt" Api.moment)
        (D.field "endsAt" Api.moment)
        (D.field "user" (D.nullable person))
        (D.oneOf [ D.field "layerName" D.string, D.succeed "" ])
        (D.oneOf [ D.field "overrideId" (D.nullable D.int), D.succeed Nothing ])


overrideDecoder : D.Decoder Override
overrideDecoder =
    D.map7 Override
        (D.field "id" D.int)
        (D.field "user" (D.nullable person))
        (D.field "startsAt" Api.moment)
        (D.field "endsAt" Api.moment)
        (D.oneOf [ D.field "reason" D.string, D.succeed "" ])
        (D.oneOf [ D.field "createdBy" (D.nullable person), D.succeed Nothing ])
        (D.field "version" D.int)


nowItem : D.Decoder NowItem
nowItem =
    D.map6 NowItem
        (D.field "scheduleId" D.int)
        (D.field "scheduleName" D.string)
        (D.field "teamName" D.string)
        (D.field "gap" D.bool)
        (D.field "current" (D.nullable span))
        (D.field "next" (D.nullable span))


shifts : D.Decoder Shifts
shifts =
    D.map6 Shifts
        (D.field "from" Api.moment)
        (D.field "to" Api.moment)
        (D.field "layers" (D.list (D.map3 (\i n s -> { id = i, name = n, shifts = s }) (D.field "layerId" D.int) (D.field "name" D.string) (D.field "shifts" (D.list span)))))
        (D.field "overrides" (D.list overrideDecoder))
        (D.field "final" (D.list span))
        (D.field "gaps" (D.list (D.map2 (\a b -> { startsAt = a, endsAt = b }) (D.field "startsAt" Api.moment) (D.field "endsAt" Api.moment))))


schedule : D.Decoder Schedule
schedule =
    D.map6 Schedule
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "teamId" D.int)
        (D.field "teamName" D.string)
        (D.field "timeZone" D.string)
        (D.field "layers" (D.list (D.map3 Layer (D.field "id" D.int) (D.field "name" D.string) (D.field "members" (D.list person)))))


fetchNow : Locale -> (Result Remote.Problem (List NowItem) -> msg) -> Cmd msg
fetchNow l toMsg =
    Api.get l "/oncall/now" (D.field "items" (D.list nowItem)) toMsg


fetchSchedules : Locale -> (Result Remote.Problem (List ScheduleSummary) -> msg) -> Cmd msg
fetchSchedules l toMsg =
    Api.get l "/schedules" (D.field "items" (D.list (D.map3 ScheduleSummary (D.field "id" D.int) (D.field "name" D.string) (D.field "teamName" D.string)))) toMsg


fetchSchedule : Locale -> Int -> (Result Remote.Problem Schedule -> msg) -> Cmd msg
fetchSchedule l id toMsg =
    Api.get l ("/schedules/" ++ String.fromInt id) schedule toMsg


fetchShifts : Locale -> Int -> { from : Time.Posix, to : Time.Posix } -> (Result Remote.Problem Shifts -> msg) -> Cmd msg
fetchShifts l id range toMsg =
    Api.get l
        ("/schedules/" ++ String.fromInt id ++ "/shifts?from=" ++ String.fromInt (Time.posixToMillis range.from) ++ "&to=" ++ String.fromInt (Time.posixToMillis range.to))
        shifts
        toMsg


encodeDraft : OverrideDraft -> E.Value
encodeDraft d =
    E.object
        [ ( "userId", E.int d.userId )
        , ( "startsAt", Api.encodeMoment d.startsAt )
        , ( "endsAt", Api.encodeMoment d.endsAt )
        , ( "reason", E.string d.reason )
        , ( "version", E.int d.version )
        ]


createOverride : Locale -> Int -> OverrideDraft -> (KlarApi.Reply Override -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
createOverride l scheduleId d toMsg =
    Api.send l "POST" ("/schedules/" ++ String.fromInt scheduleId ++ "/overrides") (Just (encodeDraft d)) overrideDecoder toMsg


updateOverride : Locale -> Int -> OverrideDraft -> (KlarApi.Reply Override -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
updateOverride l id d toMsg =
    Api.send l "PUT" ("/overrides/" ++ String.fromInt id) (Just (encodeDraft d)) overrideDecoder toMsg


deleteOverride : Locale -> Int -> (KlarApi.Reply () -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
deleteOverride l id toMsg =
    Api.send l "DELETE" ("/overrides/" ++ String.fromInt id) Nothing (D.succeed ()) toMsg


type alias Policy =
    { id : Int
    , name : String
    , teamId : Int
    , teamName : String
    , levels : List { delayMinutes : Int, scheduleName : String, userName : String }
    }


type alias Mine =
    { scheduleId : Int, scheduleName : String, startsAt : Time.Posix, endsAt : Time.Posix }


fetchPolicies : Locale -> (Result Remote.Problem (List Policy) -> msg) -> Cmd msg
fetchPolicies l toMsg =
    Api.get l
        "/policies"
        (D.field "items"
            (D.list
                (D.map5 Policy
                    (D.field "id" D.int)
                    (D.field "name" D.string)
                    (D.field "teamId" D.int)
                    (D.field "teamName" D.string)
                    (D.field "levels"
                        (D.list
                            (D.map3 (\d s u -> { delayMinutes = d, scheduleName = s, userName = u })
                                (D.field "delayMinutes" D.int)
                                (D.oneOf [ D.field "scheduleName" D.string, D.succeed "" ])
                                (D.oneOf [ D.field "userName" D.string, D.succeed "" ])
                            )
                        )
                    )
                )
            )
        )
        toMsg


{-| The shifts of the signed-in person in the next weeks.
-}
fetchMine : Locale -> (Result Remote.Problem (List Mine) -> msg) -> Cmd msg
fetchMine l toMsg =
    Api.get l
        "/oncall/mine"
        (D.field "items"
            (D.list
                (D.map4 Mine
                    (D.field "scheduleId" D.int)
                    (D.field "scheduleName" D.string)
                    (D.field "startsAt" Api.moment)
                    (D.field "endsAt" Api.moment)
                )
            )
        )
        toMsg
