module Api.Rollouts exposing
    ( Detail
    , Health
    , Rollout
    , column
    , detailDecoder
    , listDecoder
    , rolloutDecoder
    )

{-| Staged rollouts (E4): the types and decoders.
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Time


type alias Rollout =
    { id : Int
    , flagKey : String
    , flagName : String
    , env : String
    , variation : String
    , stages : List Int
    , stage : Int
    , percent : Int
    , stageStartedAt : Time.Posix
    , availableAt : Maybe Time.Posix
    , minSoakHours : Int
    , status : String
    , pausedByGuard : Bool
    , version : Int
    }


rolloutDecoder : Decoder Rollout
rolloutDecoder =
    Decode.map8 Rollout
        (Decode.field "id" Decode.int)
        (Decode.field "flagKey" Decode.string)
        (Decode.field "flagName" Decode.string)
        (Decode.field "env" Decode.string)
        (Decode.field "variation" Decode.string)
        (Decode.field "stages" (Decode.list Decode.int))
        (Decode.field "stage" Decode.int)
        (Decode.field "percent" Decode.int)
        |> Decode.andThen
            (\partial ->
                Decode.map6 partial
                    (Decode.field "stageStartedAt" Json.momentOr)
                    (Decode.field "availableAt" (Decode.nullable Json.moment))
                    (Decode.field "minSoakHours" Decode.int)
                    (Decode.field "status" Decode.string)
                    (Decode.field "pausedByGuard" Decode.bool)
                    (Decode.field "version" Decode.int)
            )


listDecoder : Decoder (List Rollout)
listDecoder =
    Decode.field "items" (Decode.list rolloutDecoder)


{-| The health of one side of a rollout over the last 24 hours.
-}
type alias Health =
    { tenants : Int
    , requests : Int
    , errors : Int
    , errorShare : Float
    , deliveries : Int
    , failures : Int
    , failureShare : Float
    }


type alias Detail =
    { rollout : Rollout
    , exposed : Health
    , unexposed : Health
    , guardWouldPause : String
    }


healthDecoder : Decoder Health
healthDecoder =
    Decode.map7 Health
        (Decode.field "tenants" Decode.int)
        (Decode.field "requests" Decode.int)
        (Decode.field "errors" Decode.int)
        (Decode.field "errorShare" Decode.float)
        (Decode.field "deliveries" Decode.int)
        (Decode.field "failures" Decode.int)
        (Decode.field "failureShare" Decode.float)


detailDecoder : Decoder Detail
detailDecoder =
    Decode.map4 Detail
        (Decode.field "rollout" rolloutDecoder)
        (Decode.field "exposed" healthDecoder)
        (Decode.field "unexposed" healthDecoder)
        (Decode.field "guardWouldPause" Decode.string)


{-| The board column of a rollout: -1 Draft, 0 to 4 the stages, 5 Ended.
-}
column : Rollout -> Int
column rollout =
    case rollout.status of
        "draft" ->
            -1

        "completed" ->
            5

        "rolledBack" ->
            5

        _ ->
            clamp 0 4 rollout.stage
