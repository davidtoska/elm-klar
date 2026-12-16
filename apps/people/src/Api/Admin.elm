module Api.Admin exposing
    ( Account
    , Created
    , PermissionInfo
    , RoleInfo
    , Roles
    , accountDecoder
    , accountPageDecoder
    , createdDecoder
    , grantBody
    , has
    , rolesDecoder
    , setGrant
    )

{-| The accounts and the role matrix of the administration screens.
-}

import Api exposing (Page, andMap, pageDecoder)
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Time


type alias Account =
    { id : Int
    , employeeId : Int
    , name : String
    , number : String
    , email : String
    , role : String
    , active : Bool
    , version : Int
    , lastSignIn : Maybe Time.Posix
    , self : Bool
    }


accountDecoder : Decoder Account
accountDecoder =
    D.succeed Account
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "email" D.string)
        |> andMap (D.field "role" D.string)
        |> andMap (D.field "active" D.bool)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "lastSignIn" (D.nullable Api.moment))
        |> andMap (D.field "self" D.bool)


accountPageDecoder : Decoder (Page Account)
accountPageDecoder =
    pageDecoder accountDecoder


{-| The answer to a new account: the account and the one-time password.
-}
type alias Created =
    { user : Account, temporaryPassword : String }


createdDecoder : Decoder Created
createdDecoder =
    D.map2 Created (D.field "user" accountDecoder) (D.field "temporaryPassword" D.string)


type alias RoleInfo =
    { id : String, label : String, labelNb : String, locked : Bool }


type alias PermissionInfo =
    { key : String, group : String, label : String, labelNb : String }


{-| The roles, the permissions and which role holds which.
-}
type alias Roles =
    { roles : List RoleInfo
    , permissions : List PermissionInfo
    , grants : Dict String (List String)
    }


rolesDecoder : Decoder Roles
rolesDecoder =
    D.map3 Roles
        (D.field "roles" (D.list (D.map4 RoleInfo (D.field "id" D.string) (D.field "label" D.string) (D.field "labelNb" D.string) (D.field "locked" D.bool))))
        (D.field "permissions" (D.list (D.map4 PermissionInfo (D.field "key" D.string) (D.field "group" D.string) (D.field "label" D.string) (D.field "labelNb" D.string))))
        (D.field "grants" (D.dict (D.list D.string)))


has : String -> String -> Roles -> Bool
has role permission roles =
    Dict.get role roles.grants |> Maybe.withDefault [] |> List.member permission


setGrant : String -> String -> Bool -> Roles -> Roles
setGrant role permission granted roles =
    let
        current =
            Dict.get role roles.grants |> Maybe.withDefault []

        next =
            if granted then
                if List.member permission current then
                    current

                else
                    current ++ [ permission ]

            else
                List.filter ((/=) permission) current
    in
    { roles | grants = Dict.insert role next roles.grants }


{-| The body of a save: one entry per changed cell.
-}
grantBody : List ( String, String, Bool ) -> E.Value
grantBody cells =
    E.object
        [ ( "changes"
          , E.list
                (\( role, permission, granted ) ->
                    E.object [ ( "role", E.string role ), ( "permission", E.string permission ), ( "granted", E.bool granted ) ]
                )
                cells
          )
        ]
