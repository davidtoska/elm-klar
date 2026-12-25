module QueueTest exposing (suite)

{-| Which row of a work queue is open while a search narrows it.
-}

import Expect
import Queue
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Queue"
        [ describe "keep" keeps, describe "onward" goesOnward ]


keeps : List Test
keeps =
    [ test "the open row stays while the search shows it" <|
        \_ -> Queue.keep identity [ "a", "b" ] (Just "b") |> Expect.equal (Just "b")
    , test "the first hit opens when the search hides the open row" <|
        \_ -> Queue.keep identity [ "b", "c" ] (Just "a") |> Expect.equal (Just "b")
    , test "nothing is open when nothing is found" <|
        \_ -> Queue.keep identity [] (Just "a") |> Expect.equal Nothing
    , test "the first hit opens when nothing was open" <|
        \_ -> Queue.keep identity [ "a", "b" ] Nothing |> Expect.equal (Just "a")
    ]


{-| The rows are "a" to "d"; the last list says which of them still wait.
-}
goesOnward : List Test
goesOnward =
    let
        onward open answered waits =
            Queue.onward identity { open = open, answered = answered } (\key -> List.member key waits) [ "a", "b", "c", "d" ]
    in
    [ test "the open row stays when others were answered" <|
        \_ -> onward (Just "a") [ "b", "c" ] [ "a", "d" ] |> Expect.equal (Just "a")
    , test "the next that waits opens after the open one was answered" <|
        \_ -> onward (Just "b") [ "b" ] [ "a", "d" ] |> Expect.equal (Just "d")
    , test "from the top when none waits below" <|
        \_ -> onward (Just "d") [ "d" ] [ "a", "c" ] |> Expect.equal (Just "a")
    , test "none when all are answered" <|
        \_ -> onward (Just "a") [ "a", "b", "c", "d" ] [] |> Expect.equal Nothing
    ]
