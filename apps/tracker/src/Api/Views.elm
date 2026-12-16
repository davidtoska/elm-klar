module Api.Views exposing
    ( Record
    , Scope(..)
    , applyChange
    , create
    , listDecoder
    , listPath
    , navigation
    , recordDecoder
    , remove
    , reorder
    , scopeCode
    , toSaved
    , update
    )

{-| The saved views of the server: a record per view (`GET /api/views`) and the two ways to turn
it into a `SavedViews.SavedView` of Klar and back. The stored `json` is what
`SavedViews.encode` writes; a seeded view holds flat list parameters (`{"assignee":"me"}`) and is
read as one condition per parameter.
-}

import Api exposing (Failure)
import Dict
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Rule as Rule exposing (Operator(..))
import Klar.SavedViews as SavedViews


type Scope
    = Issues
    | Mine


scopeCode : Scope -> String
scopeCode scope =
    case scope of
        Issues ->
            "issues"

        Mine ->
            "my"


type alias Record =
    { id : Int
    , userId : Int
    , ownerName : String
    , scope : String
    , name : String
    , data : D.Value
    , shared : Bool
    , position : Int
    , version : Int
    }


recordDecoder : Decoder Record
recordDecoder =
    D.map8
        (\id userId ownerName scope name data shared ( position, version ) ->
            { id = id, userId = userId, ownerName = ownerName, scope = scope, name = name, data = data, shared = shared, position = position, version = version }
        )
        (D.field "id" D.int)
        (D.field "userId" D.int)
        (D.field "ownerName" D.string)
        (D.field "scope" D.string)
        (D.field "name" D.string)
        (D.field "json" D.value)
        (D.field "shared" D.bool)
        (D.map2 Tuple.pair (D.field "position" D.int) (D.field "version" D.int))


listDecoder : Decoder (List Record)
listDecoder =
    D.field "items" (D.list recordDecoder)


listPath : Scope -> String
listPath scope =
    "views?scope=" ++ scopeCode scope


{-| The views for Klar's list: the person's own are theirs to change, the others' are locked.
-}
toSaved : Int -> Record -> SavedViews.SavedView
toSaved me record =
    let
        base =
            case D.decodeValue SavedViews.decoder record.data of
                Ok saved ->
                    saved

                Err _ ->
                    SavedViews.savedView record.name (fromParams record.data)

        named =
            { base
                | name = record.name
                , isShared = record.shared
                , key = Just (String.fromInt record.id)
                , isLocked = record.userId /= me
            }
    in
    named


{-| A seeded view: each list parameter is a condition. "none" is an empty one, a comma list any of.
-}
fromParams : D.Value -> Rule.Rule
fromParams value =
    D.decodeValue (D.dict D.string) value
        |> Result.withDefault Dict.empty
        |> Dict.toList
        |> List.map
            (\( field, text ) ->
                if text == "none" then
                    Rule.when field IsEmpty []

                else if String.contains "," text then
                    Rule.isAnyOf field (String.split "," text)

                else
                    Rule.is field text
            )
        |> Rule.allOf


{-| The first five views of the person's own, in the order of the list: the ones in the navigation.
-}
navigation : Int -> List Record -> List Record
navigation me records =
    records
        |> List.filter (\r -> r.userId == me && r.scope == "issues")
        |> List.take 5



-- REQUESTS


create : String -> Scope -> SavedViews.SavedView -> (Result Failure Record -> msg) -> Cmd msg
create key scope saved =
    Api.send
        { method = "POST"
        , path = "views"
        , body =
            Just
                (E.object
                    [ ( "name", E.string saved.name )
                    , ( "scope", E.string (scopeCode scope) )
                    , ( "json", SavedViews.encode saved )
                    , ( "shared", E.bool saved.isShared )
                    ]
                )
        , key = Just key
        }
        recordDecoder


{-| Save what Klar changed in a view: the name, the stored rule, the share switch.
-}
update : String -> Record -> SavedViews.SavedView -> (Result Failure Record -> msg) -> Cmd msg
update key record saved =
    Api.send
        { method = "PUT"
        , path = "views/" ++ String.fromInt record.id
        , body =
            Just
                (E.object
                    [ ( "version", E.int record.version )
                    , ( "name", E.string saved.name )
                    , ( "json", SavedViews.encode saved )
                    , ( "shared", E.bool saved.isShared )
                    ]
                )
        , key = Just key
        }
        recordDecoder


remove : String -> Int -> (Result Failure () -> msg) -> Cmd msg
remove key id =
    Api.send { method = "DELETE", path = "views/" ++ String.fromInt id, body = Nothing, key = Just key } (D.succeed ())


reorder : String -> List Int -> (Result Failure (List Record) -> msg) -> Cmd msg
reorder key ids =
    Api.send { method = "PUT", path = "views/order", body = Just (E.object [ ( "ids", E.list E.int ids ) ]), key = Just key } listDecoder


{-| One change of Klar's list as a request, matched with the records by the key of the view.
`step` numbers the Idempotency-Keys of a batch.
-}
applyChange : String -> Scope -> List Record -> SavedViews.Change -> (Result Failure () -> msg) -> Cmd msg
applyChange keyBase scope records change toMsg =
    let
        recordOf saved =
            saved.key |> Maybe.andThen String.toInt |> Maybe.andThen (\id -> List.filter (\r -> r.id == id) records |> List.head)

        done =
            Result.map (\_ -> ())
    in
    case change of
        SavedViews.Created saved ->
            create (keyBase ++ "-c-" ++ saved.name) scope saved (done >> toMsg)

        SavedViews.Updated saved ->
            case recordOf saved of
                Just record ->
                    update (keyBase ++ "-u-" ++ String.fromInt record.id ++ "-" ++ String.fromInt record.version) record saved (done >> toMsg)

                Nothing ->
                    Cmd.none

        SavedViews.Deleted key ->
            case String.toInt key of
                Just id ->
                    remove (keyBase ++ "-d-" ++ key) id toMsg

                Nothing ->
                    Cmd.none
