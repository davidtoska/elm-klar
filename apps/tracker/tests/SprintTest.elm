module SprintTest exposing (suite)

import Expect
import Sprint
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Sprint.idealLine"
        [ test "falls evenly over working days" <|
            \_ -> Sprint.idealLine 10 [ False, False, False, False, False ] |> Expect.equal [ 8, 6, 4, 2, 0 ]
        , test "stays flat over a weekend" <|
            \_ -> Sprint.idealLine 8 [ False, False, True, True, False, False ] |> Expect.equal [ 6, 4, 4, 4, 2, 0 ]
        , test "no working days keeps the points" <|
            \_ -> Sprint.idealLine 5 [ True, True ] |> Expect.equal [ 5, 5 ]
        , test "ends at zero and starts at or below the total" <|
            \_ ->
                let
                    line =
                        Sprint.idealLine 13 [ False, False, False, True, True, False, False, False ]
                in
                Expect.all
                    [ \l -> Expect.equal (List.reverse l |> List.head) (Just 0)
                    , \l -> Expect.equal (List.all (\v -> v <= 13) l) True
                    ]
                    line
        ]
