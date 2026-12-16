module Page.Dispatch.Columns exposing (allowed, columnIds, orderColumns, parseRoute, routeColumnId, routeColumns, routeOf, unassignedId)

{-| The columns of the two boards, built from the server's answer. Column ids are text: the
statuses on board A, `unassigned` and `route-<id>` on board B.
-}

import Api
import Api.Board as Board
import Copy.Dispatch as Words
import Copy.Routes as RouteWords
import Klar.Ids as Ids exposing (Ids)
import Klar.Kanban as Kanban
import Klar.Locale exposing (Locale)


columnIds : Ids String
columnIds =
    Ids.string


unassignedId : String
unassignedId =
    "unassigned"


routeColumnId : Int -> String
routeColumnId id =
    "route-" ++ String.fromInt id


parseRoute : String -> Maybe Int
parseRoute column =
    if String.startsWith "route-" column then
        String.toInt (String.dropLeft 6 column)

    else
        Nothing


{-| Board A: one column per status, the loading column limited by the depot's bays.
-}
routeColumns : Locale -> Board.Data -> List (Kanban.Column String Board.Route)
routeColumns locale data =
    List.map
        (\( status, routes ) ->
            let
                column =
                    Kanban.column status (RouteWords.statusName locale status) routes
            in
            if status == "loading" then
                case Kanban.limit data.loadingBays of
                    Just limit ->
                        Kanban.withLimit limit column

                    Nothing ->
                        column

            else
                column
        )
        data.columns


{-| Board B: the unassigned orders, then one column per route that can still take work, its title
carrying the free capacity and the slack.
-}
orderColumns : Locale -> Board.Data -> List (Kanban.Column String Api.Order)
orderColumns locale data =
    Kanban.column unassignedId (Words.word locale "unassigned") data.unassigned
        :: List.map (\r -> Kanban.column (routeColumnId r.id) (Words.columnTitle locale r.code r.freeG r.slackMin) r.orders) data.open


routeOf : Board.Data -> Int -> Maybe Board.Route
routeOf data id =
    data.columns
        |> List.concatMap Tuple.second
        |> List.filter (\r -> r.id == id)
        |> List.head


{-| The moves of the route state machine the board offers (the server has the rest of the rules).
-}
allowed : String -> String -> Bool
allowed from to =
    List.member ( from, to ) [ ( "draft", "published" ), ( "published", "draft" ), ( "published", "loading" ), ( "loading", "out" ), ( "out", "completed" ) ]
