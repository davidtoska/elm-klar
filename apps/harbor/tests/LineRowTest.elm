module LineRowTest exposing (suite)

import Expect
import Json.Decode as D
import Page.LineRow as LineRow
import Test exposing (Test, describe, test)


row : String -> String -> Result D.Error LineRow.Row
row quantity cost =
    D.decodeString LineRow.rowDecoder ("{\"id\":\"line-1\",\"product\":\"dock\",\"productTitle\":\"Dock\",\"site\":\"site-01\",\"quantity\":" ++ quantity ++ ",\"price\":200000,\"discount\":0,\"vatBp\":2500,\"cost\":" ++ cost ++ "}")


suite : Test
suite =
    describe "Page.LineRow.sameLines: a new revision is a conflict only when the lines differ (harbor-g1-5)"
        [ test "the same values are the same lines, whatever the server has worked out" <|
            \_ -> Result.map2 (\a b -> LineRow.sameLines [ a ] [ b ]) (row "4" "100") (row "4" "200") |> Expect.equal (Ok True)
        , test "another quantity is not" <|
            \_ -> Result.map2 (\a b -> LineRow.sameLines [ a ] [ b ]) (row "4" "100") (row "9" "100") |> Expect.equal (Ok False)
        , test "a line more is not" <|
            \_ -> Result.map (\a -> LineRow.sameLines [ a ] [ a, a ]) (row "4" "100") |> Expect.equal (Ok False)
        ]
