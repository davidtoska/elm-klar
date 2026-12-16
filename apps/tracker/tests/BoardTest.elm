module BoardTest exposing (suite)

import Expect
import Json.Decode as D
import Page.Board.Data as Data
import Reports
import Test exposing (Test, describe, test)


board : String -> String -> String -> Reports.Board
board scope active filtered =
    ("{\"projectId\":1,\"scope\":\""
        ++ scope
        ++ "\",\"hasActiveSprint\":"
        ++ active
        ++ ",\"filtered\":"
        ++ filtered
        ++ ",\"people\":[{\"id\":3,\"name\":\"Mia Dahl\"}],\"columns\":[{\"key\":\"review\",\"name\":\"In review\",\"category\":\"doing\",\"position\":3,\"limit\":5,\"count\":5,\"total\":5,\"more\":0,\"points\":9,\"items\":[]},{\"key\":\"done\",\"name\":\"Done\",\"category\":\"done\",\"position\":4,\"limit\":null,\"count\":0,\"total\":0,\"more\":0,\"points\":0,\"items\":[]}]}"
    )
        |> D.decodeString Reports.boardDecoder
        |> Result.withDefault { projectId = 0, scope = "", hasActiveSprint = False, filtered = False, people = [], blocked = [], columns = [] }


suite : Test
suite =
    describe "the board answer"
        [ test "the limit and the count of a column are read, a done column has no limit" <|
            \_ ->
                board "sprint" "true" "false"
                    |> .columns
                    |> List.map (\c -> ( c.key, c.limit, c.count ))
                    |> Expect.equal [ ( "review", Just 5, 5 ), ( "done", Nothing, 0 ) ]
        , test "the component limit is on in the default scope without a filter" <|
            \_ ->
                Data.limitsOn (board "sprint" "true" "false") |> Expect.equal True
        , test "the wider scope has no component limit: the server is the guard" <|
            \_ ->
                Data.limitsOn (board "all" "true" "false") |> Expect.equal False
        , test "a filter turns the component limit off" <|
            \_ ->
                Data.limitsOn (board "sprint" "true" "true") |> Expect.equal False
        , test "a project without an active sprint counts its whole project, so the limit stays on" <|
            \_ ->
                Data.limitsOn (board "all" "false" "false") |> Expect.equal True
        , test "the people with cards are read" <|
            \_ ->
                board "sprint" "true" "false" |> .people |> List.map .name |> Expect.equal [ "Mia Dahl" ]
        ]
