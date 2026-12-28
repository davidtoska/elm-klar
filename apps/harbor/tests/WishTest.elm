module WishTest exposing (suite)

import Expect
import Klar.Remote as Remote
import Test exposing (Test, describe, test)
import Wish exposing (Wish)


press : Int -> Wish -> ( Wish, { number : String, revision : Int } )
press =
    Wish.begin "order-1"


lost : Wish -> Wish
lost =
    Wish.settle (Err (Remote.problem Remote.network))


suite : Test
suite =
    describe "Wish"
        [ test "a press after a lost reply is the same command, also when the page has read a newer revision" <|
            \_ ->
                let
                    ( pressed, once ) =
                        press 4 Wish.first
                in
                press 5 (lost pressed) |> Tuple.second |> Expect.equal once
        , test "a fault of the server or an answer nobody could read keeps it too" <|
            \_ ->
                [ Remote.server, Remote.unknown, Remote.timeout, Remote.unauthorized, Remote.validation ]
                    |> List.map (\kind -> Tuple.first (press 4 Wish.first) |> Wish.settle (Err (Remote.problem kind)) |> press 5 |> Tuple.second)
                    |> Expect.equal (List.repeat 5 { number = "0", revision = 4 })
        , test "when somebody else was first, the next press is about the record as it is now" <|
            \_ ->
                Tuple.first (press 4 Wish.first)
                    |> Wish.settle (Err (Remote.problem Remote.conflict))
                    |> press 5
                    |> Tuple.second
                    |> .revision
                    |> Expect.equal 5
        , test "a granted wish is over" <|
            \_ ->
                Tuple.first (press 4 Wish.first)
                    |> Wish.settle (Ok ())
                    |> press 5
                    |> Tuple.second
                    |> Expect.equal { number = "1", revision = 5 }
        , test "a form that is opened again is another wish" <|
            \_ ->
                lost (Tuple.first (press 4 Wish.first))
                    |> Wish.next
                    |> press 5
                    |> Tuple.second
                    |> Expect.equal { number = "1", revision = 5 }
        , test "another record is sent with its own revision" <|
            \_ ->
                lost (Tuple.first (press 4 Wish.first))
                    |> Wish.begin "order-2" 9
                    |> Tuple.second
                    |> .revision
                    |> Expect.equal 9
        ]
