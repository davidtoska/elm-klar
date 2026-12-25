module Api.Members exposing (Member, listParams, memberDecoder, mfaKinds, statuses)

{-| The Members list of one tenant: the row, its decoder, the closed sets the filters offer and
the mapping from the filter bar's rule to the server's query (COMMON 1.12).
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Time


type alias Member =
    { id : Int
    , name : String
    , email : String
    , roleName : String
    , active : Bool
    , mfa : String
    , lastSeenAt : Maybe Time.Posix
    , createdAt : Time.Posix
    }


statuses : List String
statuses =
    [ "active", "inactive" ]


mfaKinds : List String
mfaKinds =
    [ "none", "totp" ]


memberDecoder : Decoder Member
memberDecoder =
    Decode.map8 Member
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "email" Decode.string)
        (Decode.field "roleName" Decode.string)
        (Decode.field "active" Decode.bool)
        (Decode.field "mfa" Decode.string)
        (Decode.field "lastSeenAt" (Decode.nullable Json.moment))
        (Decode.field "createdAt" Json.momentOr)


{-| `status` and `mfa` as the server's one-value parameters.
-}
listParams : List (Rule.Field row) -> ServerList.Request -> List ( String, String )
listParams fields request =
    List.filterMap
        (\name ->
            Rule.valuesOf fields name request.rule
                |> Maybe.andThen List.head
                |> Maybe.map (\value -> ( name, value ))
        )
        [ "status", "mfa" ]
