module ListContextTest exposing (suite)

import Expect
import ListContext
import Test exposing (Test, describe, test)


keys : List String
keys =
    [ "WEB-1", "WEB-2", "WEB-3" ]


suite : Test
suite =
    describe "ListContext"
        [ test "next and previous inside the list" <|
            \_ ->
                Expect.equal ( ListContext.next "WEB-2" keys, ListContext.previous "WEB-2" keys ) ( Just "WEB-3", Just "WEB-1" )
        , test "nothing past the ends" <|
            \_ ->
                Expect.equal ( ListContext.previous "WEB-1" keys, ListContext.next "WEB-3" keys ) ( Nothing, Nothing )
        , test "an issue that is not in the list has no neighbour" <|
            \_ ->
                Expect.equal ( ListContext.next "API-9" keys, ListContext.previous "API-9" keys ) ( Nothing, Nothing )
        ]
