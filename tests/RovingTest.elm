module RovingTest exposing (suite)

{-| The pure helpers of a "one Tab stop, the arrows move" group.
-}

import Expect
import Klar.Internal.Roving as Roving exposing (Axis(..), Roving)
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Klar.Internal.Roving"
        [ tabStop
        , movement
        ]


group : Roving String
group =
    { ids = [ "a", "b", "c", "d" ]
    , current = Just "b"
    , disabled = always False
    , axis = Horizontal
    , wrap = False
    }


tabStop : Test
tabStop =
    describe "the Tab stop"
        [ test "exactly one item has tabindex 0: the current one" <|
            \_ ->
                List.map (Roving.tabIndex group) group.ids
                    |> Expect.equal [ -1, 0, -1, -1 ]
        , test "no current item: the first one" <|
            \_ ->
                List.map (Roving.tabIndex { group | current = Nothing }) group.ids
                    |> Expect.equal [ 0, -1, -1, -1 ]
        , test "a current item that is gone: the first one" <|
            \_ ->
                List.map (Roving.tabIndex { group | current = Just "zzz" }) group.ids
                    |> Expect.equal [ 0, -1, -1, -1 ]
        , test "a disabled current item hands the stop to the first enabled one" <|
            \_ ->
                List.map (Roving.tabIndex { group | disabled = \id -> id == "a" || id == "b" }) group.ids
                    |> Expect.equal [ -1, -1, 0, -1 ]
        , test "a disabled item is never the stop, even the first" <|
            \_ ->
                Roving.resolve { group | current = Nothing, disabled = (==) "a" }
                    |> Expect.equal (Just "b")
        , test "a group with no enabled item has no stop" <|
            \_ ->
                Roving.resolve { group | disabled = always True }
                    |> Expect.equal Nothing
        , test "an empty group has no stop" <|
            \_ ->
                Roving.resolve { group | ids = [] }
                    |> Expect.equal Nothing
        ]


movement : Test
movement =
    describe "the keys"
        [ test "in the middle: both arrows, Home and End" <|
            \_ ->
                Roving.moves group "b"
                    |> Expect.equal [ ( "ArrowLeft", "a" ), ( "ArrowRight", "c" ), ( "Home", "a" ), ( "End", "d" ) ]
        , test "the first item has no ArrowLeft and no Home without wrap" <|
            \_ ->
                Roving.moves group "a"
                    |> Expect.equal [ ( "ArrowRight", "b" ), ( "End", "d" ) ]
        , test "the last item has no ArrowRight and no End without wrap" <|
            \_ ->
                Roving.moves group "d"
                    |> Expect.equal [ ( "ArrowLeft", "c" ), ( "Home", "a" ) ]
        , test "with wrap the arrows go round" <|
            \_ ->
                Roving.moves { group | wrap = True } "a"
                    |> Expect.equal [ ( "ArrowLeft", "d" ), ( "ArrowRight", "b" ), ( "End", "d" ) ]
        , test "disabled items are skipped by the arrows, Home and End" <|
            \_ ->
                Roving.moves { group | disabled = \id -> id == "a" || id == "c" } "b"
                    |> Expect.equal [ ( "ArrowRight", "d" ), ( "End", "d" ) ]
        , test "a vertical group uses Up and Down" <|
            \_ ->
                Roving.moves { group | axis = Vertical } "b"
                    |> Expect.equal [ ( "ArrowUp", "a" ), ( "ArrowDown", "c" ), ( "Home", "a" ), ( "End", "d" ) ]
        , test "both axes bind both pairs of arrows" <|
            \_ ->
                Roving.moves { group | axis = Both } "b"
                    |> List.map Tuple.first
                    |> Expect.equal [ "ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown", "Home", "End" ]
        , test "a group of one has no keys, with or without wrap" <|
            \_ ->
                Expect.equal
                    ( Roving.moves { group | ids = [ "a" ] } "a"
                    , Roving.moves { group | ids = [ "a" ], wrap = True } "a"
                    )
                    ( [], [] )
        , test "keys turns each destination into a message" <|
            \_ ->
                Roving.keys group (\id -> "to " ++ id) "c"
                    |> Expect.equal [ ( "ArrowLeft", "to b" ), ( "ArrowRight", "to d" ), ( "Home", "to a" ), ( "End", "to d" ) ]
        ]
