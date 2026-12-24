module Api.Dashboards exposing (Dashboard, Panel, Row, addPanel, create, decoder, delete, get, list, save, star)

{-| The dashboard routes (screen 27). A panel holds an `Explore.Query`; its numbers come from `/metrics/query`.
-}

import Api
import Explore
import Json.Decode as D
import Json.Encode as E
import Klar.Locale exposing (Locale)
import Klar.Rule as Rule


type alias Row =
    { id : Int, title : String, description : String, teamId : Int, teamName : String, ownerName : String, panelCount : Int, starred : Bool }


{-| `id` is 0 for a panel the server has not seen.
-}
type alias Panel =
    { id : Int, title : String, span : Int, query : Explore.Query }


type alias Dashboard =
    { row : Row, version : Int, panels : List Panel }


rowDecoder : D.Decoder Row
rowDecoder =
    D.map8 Row
        (D.field "id" D.int)
        (D.field "title" D.string)
        (D.field "description" D.string)
        (D.at [ "team", "id" ] D.int)
        (D.at [ "team", "name" ] D.string)
        (D.field "ownerName" D.string)
        (D.field "panelCount" D.int)
        (D.field "starred" D.bool)


decoder : D.Decoder Dashboard
decoder =
    D.map3 Dashboard rowDecoder (D.field "version" D.int) (D.field "panels" (D.list panelDecoder))


panelDecoder : D.Decoder Panel
panelDecoder =
    D.map4 Panel
        (D.field "id" D.int)
        (D.field "title" D.string)
        (D.field "span" D.int)
        (D.map5 Explore.Query
            (D.field "kind" D.string)
            (D.field "metric" D.string)
            (D.field "agg" D.string)
            (D.field "groupBy" D.string)
            (D.field "scope" (D.oneOf [ D.null Rule.emptyGroup, Rule.decoder ]))
        )


encodePanel : Panel -> E.Value
encodePanel panel =
    E.object
        [ ( "id", E.int panel.id )
        , ( "title", E.string panel.title )
        , ( "span", E.int panel.span )
        , ( "kind", E.string panel.query.kind )
        , ( "metric", E.string panel.query.metric )
        , ( "agg", E.string panel.query.agg )
        , ( "groupBy", E.string panel.query.groupBy )
        , ( "scope"
          , if Rule.isEmpty panel.query.scope then
                E.null

            else
                Rule.encode panel.query.scope
          )
        ]


list : Locale -> (Result Api.Failure (List Row) -> msg) -> Cmd msg
list l toMsg =
    Api.get l "/dashboards" (D.field "items" (D.list rowDecoder)) toMsg


path : Int -> String
path id =
    "/dashboards/" ++ String.fromInt id


get : Locale -> Int -> (Result Api.Failure Dashboard -> msg) -> Cmd msg
get l id toMsg =
    Api.get l (path id) decoder toMsg


create : Locale -> String -> { title : String, description : String, teamId : Int } -> (Result Api.Failure Dashboard -> msg) -> Cmd msg
create l key draft toMsg =
    Api.send l
        "POST"
        "/dashboards"
        key
        (Just
            (E.object
                [ ( "title", E.string draft.title )
                , ( "description", E.string draft.description )
                , ( "teamId", E.int draft.teamId )
                , ( "panels", E.list encodePanel [] )
                ]
            )
        )
        decoder
        toMsg


{-| Saves title, description and every panel over the version it was loaded at.
-}
save : Locale -> String -> Int -> { title : String, description : String, version : Int, panels : List Panel } -> (Result Api.Failure Dashboard -> msg) -> Cmd msg
save l key id draft toMsg =
    Api.send l
        "PUT"
        (path id)
        key
        (Just
            (E.object
                [ ( "title", E.string draft.title )
                , ( "description", E.string draft.description )
                , ( "version", E.int draft.version )
                , ( "panels", E.list encodePanel draft.panels )
                ]
            )
        )
        decoder
        toMsg


addPanel : Locale -> String -> Int -> Panel -> (Result Api.Failure Dashboard -> msg) -> Cmd msg
addPanel l key id panel toMsg =
    Api.send l "POST" (path id ++ "/panels") key (Just (encodePanel panel)) decoder toMsg


star : Locale -> String -> Int -> Bool -> (Result Api.Failure Bool -> msg) -> Cmd msg
star l key id on toMsg =
    Api.send l "PUT" (path id ++ "/star") key (Just (E.object [ ( "starred", E.bool on ) ])) (D.field "starred" D.bool) toMsg


delete : Locale -> String -> Int -> (Result Api.Failure () -> msg) -> Cmd msg
delete l key id toMsg =
    Api.send l "DELETE" (path id) key Nothing (D.succeed ()) toMsg
