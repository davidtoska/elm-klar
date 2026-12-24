module Api.Audit exposing (Change, Row, csv, fetch)

{-| The audit log (N13b): `GET api/audit` and its CSV file. A row of an event the reader may not open
is `masked`: it says who did what and when, not what the event is called or what was changed.
-}

import Api
import Api.Csv as Csv
import Json.Decode as Decode exposing (Decoder)
import Klar.Remote exposing (Problem)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table


type alias Change =
    { field : String, before : String, after : String }


type alias Row =
    { id : Int
    , atMs : Int
    , user : String
    , userName : String
    , action : String
    , entity : String
    , entityId : String
    , summary : String
    , changes : List Change
    , masked : Bool
    }


rowDecoder : Decoder Row
rowDecoder =
    let
        and name decoder =
            Decode.map2 (|>) (Decode.field name decoder)
    in
    Decode.succeed Row
        |> and "id" Decode.int
        |> and "atMs" Decode.int
        |> and "user" Decode.string
        |> and "userName" Decode.string
        |> and "action" Decode.string
        |> and "entity" Decode.string
        |> and "entityId" Decode.string
        |> and "summary" Decode.string
        |> and "changes"
            (Decode.list
                (Decode.map3 Change (Decode.field "field" Decode.string) (Decode.field "before" Decode.string) (Decode.field "after" Decode.string))
            )
        |> and "masked" Decode.bool


{-| The filters under the server's names; the days of the period are days of `zone`.
-}
parameters : String -> List (Rule.Field Row) -> Rule.Rule -> List ( String, String )
parameters zone fields rule =
    let
        chosen name =
            Rule.valuesOf fields name rule |> Maybe.map (\values -> ( name, String.join "," values ))
    in
    ( "zone", zone )
        :: List.filterMap chosen [ "entity", "action" ]
        ++ (case List.map .values (Rule.conditionsOn fields "at" rule) of
                [ from, to ] :: _ ->
                    [ ( "from", from ), ( "to", to ) ]

                _ ->
                    []
           )


fetch : String -> List (Rule.Field Row) -> ServerList.Request -> (Result Problem (ServerList.Answer Row) -> msg) -> Cmd msg
fetch zone fields request toMsg =
    Api.call { method = "GET", path = Api.listUrl "audit" (parameters zone fields request.rule) request, key = Nothing, body = Nothing }
        (Decode.map2 ServerList.Answer
            (Decode.field "items" (Decode.list rowDecoder))
            (Decode.map Just (Decode.field "total" Decode.int))
        )
        (Result.mapError Api.toProblem >> toMsg)


csv : String -> List (Rule.Field Row) -> { query : Table.Query, rule : Rule.Rule } -> (Result Problem String -> msg) -> Cmd msg
csv zone fields current toMsg =
    Csv.get toMsg (Csv.url "audit" (parameters zone fields current.rule) current.query)
