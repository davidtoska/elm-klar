module QueueTest exposing (suite)

{-| Which row of a work queue is open while a search narrows it.
-}

import Expect
import Queue
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Queue.keep"
        [ test "the open row stays while the search shows it" <|
            \_ -> Queue.keep identity [ "a", "b" ] (Just "b") |> Expect.equal (Just "b")
        , test "the first hit opens when the search hides the open row" <|
            \_ -> Queue.keep identity [ "b", "c" ] (Just "a") |> Expect.equal (Just "b")
        , test "nothing is open when nothing is found" <|
            \_ -> Queue.keep identity [] (Just "a") |> Expect.equal Nothing
        , test "the first hit opens when nothing was open" <|
            \_ -> Queue.keep identity [ "a", "b" ] Nothing |> Expect.equal (Just "a")
        ]
