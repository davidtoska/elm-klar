module Api.Webhooks exposing
    ( Endpoint
    , EventType
    , Listing
    , Made
    , behaviours
    , body
    , endpointDecoder
    , eventTypesDecoder
    , listingDecoder
    , madeDecoder
    )

{-| The webhook endpoints of one tenant: the row (never the secret), the list, the answer of a
create (the endpoint and its signing secret, which exists only in that answer) and the event type
catalogue.
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Time


type alias Endpoint =
    { id : Int
    , url : String
    , host : String
    , description : String
    , eventTypes : List String
    , status : String
    , disabledReason : String
    , secretLast4 : String
    , simBehaviour : String
    , createdAt : Time.Posix
    , version : Int
    , successRate : Maybe Float
    , deliveries7d : Int
    , lastDeliveryAt : Maybe Time.Posix
    }


{-| How the simulated receiver can answer, in the order the form lists them.
-}
behaviours : List String
behaviours =
    [ "healthy", "flaky", "slow", "down", "gone" ]


endpointDecoder : Decoder Endpoint
endpointDecoder =
    Decode.map8
        (\id url host description types status reason last4 ->
            \sim ( createdAt, lastDeliveryAt ) version ( rate, count ) ->
                Endpoint id url host description types status reason last4 sim createdAt version rate count lastDeliveryAt
        )
        (Decode.field "id" Decode.int)
        (Decode.field "url" Decode.string)
        (Decode.field "host" Decode.string)
        (Decode.field "description" Decode.string)
        (Decode.field "eventTypes" (Decode.list Decode.string))
        (Decode.field "status" Decode.string)
        (Decode.field "disabledReason" Decode.string)
        (Decode.field "secretLast4" Decode.string)
        |> Decode.andThen
            (\partial ->
                Decode.map4 partial
                    (Decode.field "simBehaviour" Decode.string)
                    (Decode.map2 Tuple.pair
                        (Decode.field "createdAt" Json.momentOr)
                        (Decode.field "lastDeliveryAt" (Decode.nullable Json.moment))
                    )
                    (Decode.field "version" Decode.int)
                    (Decode.map2 Tuple.pair
                        (Decode.field "successRate7d" (Decode.nullable Decode.float))
                        (Decode.field "deliveries7d" Decode.int)
                    )
            )


type alias Listing =
    { items : List Endpoint
    , limit : Int
    }


listingDecoder : Decoder Listing
listingDecoder =
    Decode.map2 Listing
        (Decode.field "items" (Decode.list endpointDecoder))
        (Decode.field "limit" Decode.int)


type alias Made =
    { endpoint : Endpoint
    , secret : String
    }


madeDecoder : Decoder Made
madeDecoder =
    Decode.map2 Made (Decode.field "endpoint" endpointDecoder) (Decode.field "secret" Decode.string)


type alias EventType =
    { key : String
    , group : String
    , description : String
    }


eventTypesDecoder : Decoder (List EventType)
eventTypesDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.map3 EventType
                (Decode.field "key" Decode.string)
                (Decode.field "group" Decode.string)
                (Decode.field "description" Decode.string)
            )
        )


{-| The body of a create or an update; an update carries the version it read.
-}
body : { url : String, description : String, eventTypes : List String, behaviour : String, version : Maybe Int } -> Encode.Value
body v =
    Encode.object
        ([ ( "url", Encode.string v.url )
         , ( "description", Encode.string v.description )
         , ( "eventTypes", Encode.list Encode.string v.eventTypes )
         , ( "simBehaviour", Encode.string v.behaviour )
         ]
            ++ (case v.version of
                    Just version ->
                        [ ( "version", Encode.int version ) ]

                    Nothing ->
                        []
               )
        )
