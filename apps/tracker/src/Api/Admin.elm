module Api.Admin exposing
    ( AuditRow
    , Change
    , RoleRow
    , Roles
    , User
    , auditPageDecoder
    , auditPath
    , changesOf
    , rolesDecoder
    , userDecoder
    , userPageDecoder
    )

{-| The wire of Administration: people, roles and audit rows with their detail.
-}

import Api exposing (Page, andMap)
import Json.Decode as D exposing (Decoder)
import Time
import Url.Builder


type alias User =
    { id : Int
    , name : String
    , email : String
    , title : String
    , role : String
    , active : Bool
    , version : Int
    , openIssues : Int
    }


userDecoder : Decoder User
userDecoder =
    D.succeed User
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "email" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "role" D.string)
        |> andMap (D.field "active" D.bool)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "openIssues" D.int)


userPageDecoder : Decoder (Page User)
userPageDecoder =
    Api.pageDecoder userDecoder


type alias RoleRow =
    { name : String, permissions : List String, people : Int }


type alias Roles =
    { roles : List RoleRow, permissions : List String, ownProject : List String }


rolesDecoder : Decoder Roles
rolesDecoder =
    D.map3 Roles
        (D.field "roles" (D.list (D.map3 RoleRow (D.field "name" D.string) (D.field "permissions" (D.list D.string)) (D.field "people" D.int))))
        (D.field "permissions" (D.list D.string))
        (D.field "ownProject" (D.list D.string))


type alias AuditRow =
    { id : Int
    , at : Time.Posix
    , userName : String
    , method : String
    , path : String
    , action : String
    , entity : String
    , entityId : Int
    , summary : String
    , detail : D.Value
    }


auditPageDecoder : Decoder (Page AuditRow)
auditPageDecoder =
    Api.pageDecoder
        (D.succeed AuditRow
            |> andMap (D.field "id" D.int)
            |> andMap (D.field "at" Api.momentDecoder)
            |> andMap (D.field "userName" D.string)
            |> andMap (D.field "method" D.string)
            |> andMap (D.field "path" D.string)
            |> andMap (D.field "action" D.string)
            |> andMap (D.field "entity" D.string)
            |> andMap (D.field "entityId" D.int)
            |> andMap (D.field "summary" D.string)
            |> andMap (D.field "detail" D.value)
        )


type alias Change =
    { field : String, from : String, to : String }


{-| The fields an edit changed, from the audit row's detail (`changes`), in the order the server gave them:
this server's own rows name them in an object, the rows of klar-go list them.
-}
changesOf : D.Value -> List Change
changesOf detail =
    let
        ends =
            D.map2 Tuple.pair (D.field "from" D.string) (D.field "to" D.string)
    in
    D.decodeValue
        (D.field "changes"
            (D.oneOf
                [ D.list (D.map2 change (D.field "field" D.string) ends)
                , D.keyValuePairs ends |> D.map (List.map (\( field, both ) -> change field both))
                ]
            )
        )
        detail
        |> Result.withDefault []


change : String -> ( String, String ) -> Change
change field ( from, to ) =
    { field = field, from = from, to = to }


{-| The address of the audit list or its CSV with the filters of the page.
-}
auditPath : Bool -> List ( String, String ) -> String
auditPath csv params =
    Url.Builder.relative
        (if csv then
            [ "audit", "export.csv" ]

         else
            [ "audit" ]
        )
        (List.map (\( k, v ) -> Url.Builder.string k v) params)
