module Api.Sso exposing (Certificate, Connection, Outside, Person, Provider, connectionDecoder, providerDecoder)

{-| The single sign-on connection of an organisation (`GET T/sso`) and the page of the simulated
identity provider (`GET /api/sso/{slug}`).
-}

import Json.Decode as Decode exposing (Decoder)
import Time


type alias Certificate =
    { subject : String
    , fingerprint : String
    , notBeforeAt : Time.Posix
    , notAfterAt : Time.Posix
    , state : String
    }


type alias Person =
    { id : Int
    , name : String
    , email : String
    }


{-| The active members whose address is in none of the verified domains: how many, and the first ones.
-}
type alias Outside =
    { count : Int
    , members : List Person
    }


type alias Connection =
    { status : String
    , entityId : String
    , ssoUrl : String
    , certificatePem : String
    , certificate : Maybe Certificate
    , enforced : Bool
    , lastTestAt : Maybe Time.Posix
    , lastTestResult : String
    , version : Int
    , slug : String
    , verifiedDomains : List String
    , outside : Outside
    , included : Bool
    }


type alias Provider =
    { slug : String
    , tenantName : String
    , entityId : String
    , members : List Person
    }


moment : Decoder Time.Posix
moment =
    Decode.map Time.millisToPosix Decode.int


connectionDecoder : Decoder Connection
connectionDecoder =
    Decode.map8 Connection
        (Decode.field "status" Decode.string)
        (Decode.field "entityId" Decode.string)
        (Decode.field "ssoUrl" Decode.string)
        (Decode.field "certificatePem" Decode.string)
        (Decode.field "certificate" (Decode.nullable certificateDecoder))
        (Decode.field "enforced" Decode.bool)
        (Decode.field "lastTestAt" (Decode.nullable moment))
        (Decode.field "lastTestResult" Decode.string)
        |> Decode.andThen
            (\make ->
                Decode.map5 make
                    (Decode.field "version" Decode.int)
                    (Decode.field "slug" Decode.string)
                    (Decode.field "verifiedDomains" (Decode.list Decode.string))
                    (Decode.field "outside" outsideDecoder)
                    (Decode.field "included" Decode.bool)
            )


certificateDecoder : Decoder Certificate
certificateDecoder =
    Decode.map5 Certificate
        (Decode.field "subject" Decode.string)
        (Decode.field "fingerprint" Decode.string)
        (Decode.field "notBeforeAt" moment)
        (Decode.field "notAfterAt" moment)
        (Decode.field "state" Decode.string)


outsideDecoder : Decoder Outside
outsideDecoder =
    Decode.map2 Outside
        (Decode.field "count" Decode.int)
        (Decode.field "members" (Decode.list personDecoder))


personDecoder : Decoder Person
personDecoder =
    Decode.map3 Person
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "email" Decode.string)


providerDecoder : Decoder Provider
providerDecoder =
    Decode.map4 Provider
        (Decode.field "slug" Decode.string)
        (Decode.field "tenantName" Decode.string)
        (Decode.field "entityId" Decode.string)
        (Decode.field "members" (Decode.list personDecoder))
