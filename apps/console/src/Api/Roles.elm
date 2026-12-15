module Api.Roles exposing
    ( Group
    , Impact
    , ImpactItem
    , Matrix
    , Option
    , Role
    , encodeChanges
    , encodeRole
    , impactDecoder
    , matrixDecoder
    , optionsDecoder
    , roleDecoder
    )

{-| Roles and the permission matrix (`GET/PUT T/roles/matrix`, `POST T/roles/matrix/impact`,
`T/roles/{id}`). Records and decoders only.
-}

import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode


type alias Role =
    { id : Int
    , name : String
    , description : String
    , system : Bool
    , baseId : Maybe Int
    , baseName : String
    , version : Int
    , members : Int
    , granted : List String
    , denied : List String
    , inherited : List String
    , effective : List String
    }


type alias Group =
    { key : String
    , permissions : List String
    }


type alias Matrix =
    { roles : List Role
    , groups : List Group
    }


type alias ImpactItem =
    { roleName : String
    , permission : String
    , access : String
    , membersAffected : Int
    }


type alias Impact =
    { items : List ImpactItem
    , total : Int
    , warnings : List String
    }


type alias Option =
    { id : Int
    , name : String
    , email : String
    }


strings : String -> Decoder (List String)
strings name =
    Decode.field name (Decode.list Decode.string)


roleDecoder : Decoder Role
roleDecoder =
    Decode.succeed Role
        |> andMap (Decode.field "id" Decode.int)
        |> andMap (Decode.field "name" Decode.string)
        |> andMap (Decode.field "description" Decode.string)
        |> andMap (Decode.field "system" Decode.bool)
        |> andMap (Decode.field "baseId" (Decode.nullable Decode.int))
        |> andMap (Decode.field "baseName" Decode.string)
        |> andMap (Decode.field "version" Decode.int)
        |> andMap (Decode.field "members" Decode.int)
        |> andMap (strings "granted")
        |> andMap (strings "denied")
        |> andMap (strings "inherited")
        |> andMap (strings "effective")


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    Decode.map2 (|>)


matrixDecoder : Decoder Matrix
matrixDecoder =
    Decode.map2 Matrix
        (Decode.field "roles" (Decode.list roleDecoder))
        (Decode.field "groups"
            (Decode.list
                (Decode.map2 Group
                    (Decode.field "key" Decode.string)
                    (Decode.field "permissions" (Decode.list Decode.string))
                )
            )
        )


impactDecoder : Decoder Impact
impactDecoder =
    Decode.map3 Impact
        (Decode.field "items"
            (Decode.list
                (Decode.map4 ImpactItem
                    (Decode.field "roleName" Decode.string)
                    (Decode.field "permission" Decode.string)
                    (Decode.field "access" Decode.string)
                    (Decode.field "membersAffected" Decode.int)
                )
            )
        )
        (Decode.field "membersAffected" Decode.int)
        (Decode.field "warnings" (Decode.list Decode.string))


optionsDecoder : Decoder (List Option)
optionsDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.map3 Option
                (Decode.field "id" Decode.int)
                (Decode.field "name" Decode.string)
                (Decode.field "email" Decode.string)
            )
        )


{-| The changes of a save or an impact question: the role, the permission, `granted`, `denied`
or `inherit`, and the version of the role that was read.
-}
encodeChanges : List { roleId : Int, permission : String, access : String, version : Int } -> Encode.Value
encodeChanges changes =
    Encode.object
        [ ( "changes"
          , Encode.list
                (\c ->
                    Encode.object
                        [ ( "roleId", Encode.int c.roleId )
                        , ( "permission", Encode.string c.permission )
                        , ( "access", Encode.string c.access )
                        , ( "version", Encode.int c.version )
                        ]
                )
                changes
          )
        ]


encodeRole : { version : Int, name : String, description : String, baseRoleId : Int } -> Encode.Value
encodeRole r =
    Encode.object
        [ ( "version", Encode.int r.version )
        , ( "name", Encode.string r.name )
        , ( "description", Encode.string r.description )
        , ( "baseRoleId", Encode.int r.baseRoleId )
        ]
