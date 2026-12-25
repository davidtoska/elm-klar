module Api.Member exposing (Detail, Effective, Role, Session, TrailRow, bulkBody, bulkDecoder, decoder, encodeUpdate, rolesDecoder)

{-| One member (`GET /api/tenants/{id}/members/{uid}`): the facts, the version a save sends back,
the sessions, the trail and the roles the tenant offers. Records and decoders only.
-}

import Api.Json as Json
import Api.Members exposing (Member, memberDecoder)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Time


type alias Role =
    { id : Int
    , name : String
    }


type alias Session =
    { id : String
    , createdAt : Time.Posix
    , lastSeenAt : Time.Posix
    , ip : String
    , userAgent : String
    }


type alias TrailRow =
    { id : Int
    , at : Time.Posix
    , userName : String
    , summary : String
    }


type alias Effective =
    { permission : String
    , from : String
    , own : Bool
    }


type alias Detail =
    { member : Member
    , roleId : Int
    , version : Int
    , sessions : List Session
    , trail : List TrailRow
    , roles : List Role
    , effective : List Effective
    , supportOpen : Bool
    }


roleDecoder : Decoder Role
roleDecoder =
    Decode.map2 Role (Decode.field "id" Decode.int) (Decode.field "name" Decode.string)


rolesDecoder : Decoder (List Role)
rolesDecoder =
    Decode.field "items" (Decode.list roleDecoder)


decoder : Decoder Detail
decoder =
    Decode.map8 Detail
        (Decode.field "member" memberDecoder)
        (Decode.at [ "member", "roleId" ] Decode.int)
        (Decode.field "version" Decode.int)
        (Decode.field "sessions"
            (Decode.list
                (Decode.map5 Session
                    (Decode.field "id" Decode.string)
                    (Decode.field "createdAt" Json.momentOr)
                    (Decode.field "lastSeenAt" Json.momentOr)
                    (Decode.field "ip" Decode.string)
                    (Decode.field "userAgent" Decode.string)
                )
            )
        )
        (Decode.field "trail"
            (Decode.list
                (Decode.map4 TrailRow
                    (Decode.field "id" Decode.int)
                    (Decode.field "at" Json.momentOr)
                    (Decode.field "userName" Decode.string)
                    (Decode.field "summary" Decode.string)
                )
            )
        )
        (Decode.field "roles" (Decode.list roleDecoder))
        (Decode.field "effective"
            (Decode.list
                (Decode.map3 Effective
                    (Decode.field "permission" Decode.string)
                    (Decode.field "from" Decode.string)
                    (Decode.field "own" Decode.bool)
                )
            )
        )
        (Decode.field "supportOpen" Decode.bool)


{-| The body of `PUT`: the version that was read, the name and the role.
-}
encodeUpdate : { version : Int, name : String, roleId : Int } -> Encode.Value
encodeUpdate update =
    Encode.object
        [ ( "version", Encode.int update.version )
        , ( "name", Encode.string update.name )
        , ( "roleId", Encode.int update.roleId )
        ]


{-| The body of the bulk action: the ids picked, or the list's query with the unticked rows.
-}
bulkBody :
    { action : String, roleId : Maybe Int }
    -> Result (List Int) { matching : List ( String, String ), except : List Int }
    -> Encode.Value
bulkBody config target =
    let
        part =
            case target of
                Err ids ->
                    [ ( "ids", Encode.list Encode.int ids ) ]

                Ok m ->
                    [ ( "matching", Encode.object (List.map (\( k, v ) -> ( k, Encode.string v )) m.matching) )
                    , ( "except", Encode.list Encode.int m.except )
                    ]
    in
    Encode.object
        (( "action", Encode.string config.action )
            :: (case config.roleId of
                    Just id ->
                        [ ( "roleId", Encode.int id ) ]

                    Nothing ->
                        []
               )
            ++ part
        )


bulkDecoder : Decoder { changed : Int, total : Int, skipped : Int }
bulkDecoder =
    Decode.map3 (\changed total results -> { changed = changed, total = total, skipped = results })
        (Decode.field "changed" Decode.int)
        (Decode.field "total" Decode.int)
        (Decode.field "results" (Decode.list (Decode.field "ok" Decode.bool))
            |> Decode.map (List.filter not >> List.length)
        )
