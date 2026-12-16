module Api.Keys exposing
    ( ApiKey
    , Check
    , Listing
    , Made
    , Trail
    , checkDecoder
    , createBody
    , decoder
    , listingDecoder
    , madeDecoder
    , scopeCatalogue
    , trailDecoder
    )

{-| The API keys of one tenant: the row (never the hash), the list with its count, the answer of a
create or rotate (the key and its secret, which exists only in that answer), and the answer of
"Check a key".
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Time


type alias ApiKey =
    { id : Int
    , name : String
    , env : String
    , prefix : String
    , last4 : String
    , scopes : List String
    , ipAllowlist : List String
    , status : String
    , createdBy : String
    , createdAt : Time.Posix
    , expiresAt : Maybe Time.Posix
    , lastUsedAt : Maybe Time.Posix
    , lastUsedIp : String
    , graceEndsAt : Maybe Time.Posix
    , version : Int
    }


{-| The scopes the server knows (F4), in the order the form lists them.
-}
scopeCatalogue : List String
scopeCatalogue =
    [ "documents.read", "documents.write", "events.read", "webhooks.manage", "usage.read" ]


decoder : Decoder ApiKey
decoder =
    Decode.map8
        (\id name env prefix last4 scopes ips status ->
            \createdBy ( createdAt, expiresAt, lastUsedAt ) ( lastUsedIp, graceEndsAt ) version ->
                ApiKey id name env prefix last4 scopes ips status createdBy createdAt expiresAt lastUsedAt lastUsedIp graceEndsAt version
        )
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "env" Decode.string)
        (Decode.field "prefix" Decode.string)
        (Decode.field "last4" Decode.string)
        (Decode.field "scopes" (Decode.list Decode.string))
        (Decode.field "ipAllowlist" (Decode.list Decode.string))
        (Decode.field "status" Decode.string)
        |> Decode.andThen
            (\partial ->
                Decode.map4 (\createdBy times used version -> partial createdBy times used version)
                    (Decode.field "createdBy" Decode.string)
                    (Decode.map3 (\a b c -> ( a, b, c ))
                        (Decode.field "createdAt" Json.momentOr)
                        (Decode.field "expiresAt" (Decode.nullable Json.moment))
                        (Decode.field "lastUsedAt" (Decode.nullable Json.moment))
                    )
                    (Decode.map2 Tuple.pair
                        (Decode.field "lastUsedIp" Decode.string)
                        (Decode.field "graceEndsAt" (Decode.nullable Json.moment))
                    )
                    (Decode.field "version" Decode.int)
            )


type alias Listing =
    { items : List ApiKey
    , active : Int
    , limit : Int
    }


listingDecoder : Decoder Listing
listingDecoder =
    Decode.map3 Listing
        (Decode.field "items" (Decode.list decoder))
        (Decode.field "active" Decode.int)
        (Decode.field "limit" Decode.int)


type alias Made =
    { key : ApiKey
    , secret : String
    }


madeDecoder : Decoder Made
madeDecoder =
    Decode.map2 Made (Decode.field "key" decoder) (Decode.field "secret" Decode.string)


type alias Trail =
    { key : ApiKey
    , events : List String
    , perDay : List Int
    }


trailDecoder : Decoder Trail
trailDecoder =
    Decode.map3 Trail
        (Decode.field "key" decoder)
        (Decode.field "trail" (Decode.list (Decode.field "summary" Decode.string)))
        (Decode.oneOf [ Decode.field "requestsPerDay" (Decode.list (Decode.field "count" Decode.int)), Decode.succeed [] ])


type alias Check =
    { found : Bool
    , name : String
    , prefix : String
    , status : String
    }


checkDecoder : Decoder Check
checkDecoder =
    Decode.field "found" Decode.bool
        |> Decode.andThen
            (\found ->
                if found then
                    Decode.field "key"
                        (Decode.map3 (Check True)
                            (Decode.field "name" Decode.string)
                            (Decode.field "prefix" Decode.string)
                            (Decode.field "status" Decode.string)
                        )

                else
                    Decode.succeed (Check False "" "" "")
            )


createBody : { name : String, env : String, scopes : List String, expiresOn : Maybe String, ips : List String } -> Encode.Value
createBody v =
    Encode.object
        ([ ( "name", Encode.string v.name )
         , ( "env", Encode.string v.env )
         , ( "scopes", Encode.list Encode.string v.scopes )
         , ( "ipAllowlist", Encode.list Encode.string v.ips )
         ]
            ++ (case v.expiresOn of
                    Just day ->
                        [ ( "expiresOn", Encode.string day ) ]

                    Nothing ->
                        []
               )
        )
