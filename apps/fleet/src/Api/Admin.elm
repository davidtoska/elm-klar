module Api.Admin exposing
    ( Account
    , AuditRow
    , Change
    , Depot
    , Options
    , Roles
    , accountDecoder
    , accountsDecoder
    , auditRowDecoder
    , depotsDecoder
    , optionsDecoder
    , rolesDecoder
    , rulesDecoder
    )

{-| The administration endpoints (plan screens 28 and 29): accounts, roles, the audit trail and
its filter options, the planning rules and the depots with their hours.
-}

import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)


required : String -> Decoder a -> Decoder (a -> b) -> Decoder b
required name decoder =
    D.map2 (|>) (D.field name decoder)


type alias Account =
    { id : Int
    , email : String
    , name : String
    , role : String
    , active : Bool
    , driverId : Maybe Int
    , driverName : String
    , depotIds : List Int
    , version : Int
    }


accountDecoder : Decoder Account
accountDecoder =
    D.succeed Account
        |> required "id" D.int
        |> required "email" D.string
        |> required "name" D.string
        |> required "role" D.string
        |> required "active" D.bool
        |> required "driverId" (D.nullable D.int)
        |> required "driverName" D.string
        |> required "depotIds" (D.list D.int)
        |> required "version" D.int


accountsDecoder : Decoder (List Account)
accountsDecoder =
    D.field "items" (D.list accountDecoder)


type alias Roles =
    { permissions : List String
    , roles : List { role : String, permissions : List String }
    }


rolesDecoder : Decoder Roles
rolesDecoder =
    D.map2 Roles
        (D.field "permissions" (D.list D.string))
        (D.field "roles"
            (D.list
                (D.map2 (\role held -> { role = role, permissions = held })
                    (D.field "role" D.string)
                    (D.field "permissions" (D.list D.string))
                )
            )
        )


{-| One field a write changed, as text: the server stores numbers and flags as they are.
-}
type alias Change =
    { field : String, from : Maybe String, to : Maybe String }


type alias AuditRow =
    { id : Int
    , at : Int
    , userName : String
    , action : String
    , entity : String
    , entityId : Maybe Int
    , summary : String
    , changes : List Change
    , other : List ( String, String )
    }


{-| `detail` holds `changes` for an edit, and for some actions other values worth showing.
-}
auditRowDecoder : Decoder AuditRow
auditRowDecoder =
    D.succeed AuditRow
        |> required "id" D.int
        |> required "at" D.int
        |> required "userName" D.string
        |> required "action" D.string
        |> required "entity" D.string
        |> required "entityId" (D.nullable D.int)
        |> required "summary" D.string
        |> required "detail" (D.oneOf [ D.field "changes" (D.list changeDecoder), D.succeed [] ])
        |> required "detail" (D.oneOf [ D.keyValuePairs scalar |> D.map others, D.succeed [] ])


others : List ( String, Maybe String ) -> List ( String, String )
others pairs =
    List.filterMap (\( key, value ) -> Maybe.map (Tuple.pair key) value) pairs |> List.filter (\( key, value ) -> key /= "changes" && value /= "")


changeDecoder : Decoder Change
changeDecoder =
    D.map3 Change (D.field "field" D.string) (side "from") (side "to")


side : String -> Decoder (Maybe String)
side name =
    D.oneOf [ D.field name scalar, D.succeed Nothing ]


scalar : Decoder (Maybe String)
scalar =
    D.oneOf
        [ D.map Just D.string
        , D.map (String.fromInt >> Just) D.int
        , D.map (String.fromFloat >> Just) D.float
        , D.map
            (\flag ->
                Just
                    (if flag then
                        "true"

                     else
                        "false"
                    )
            )
            D.bool
        , D.succeed Nothing
        ]


type alias Options =
    { users : List ( Int, String ), entities : List String, actions : List String }


optionsDecoder : Decoder Options
optionsDecoder =
    D.map3 Options
        (D.field "users" (D.list (D.map2 Tuple.pair (D.field "id" D.int) (D.field "name" D.string))))
        (D.field "entities" (D.list D.string))
        (D.field "actions" (D.list D.string))


rulesDecoder : Decoder (Dict String Int)
rulesDecoder =
    D.dict D.int


type alias Depot =
    { id : Int, code : String, name : String, city : String, opensMin : Int, closesMin : Int, cutoffMin : Int, loadingBays : Int }


depotsDecoder : Decoder (List Depot)
depotsDecoder =
    D.field "items"
        (D.list
            (D.succeed Depot
                |> required "id" D.int
                |> required "code" D.string
                |> required "name" D.string
                |> required "city" D.string
                |> required "opensMin" D.int
                |> required "closesMin" D.int
                |> required "cutoffMin" D.int
                |> required "loadingBays" D.int
            )
        )
