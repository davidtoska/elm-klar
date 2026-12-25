module WantedTest exposing (suite)

{-| A change made from an older version of a ticket is written on top of the newest one: what the
person did not touch is somebody else's to say.
-}

import Expect
import Fmt
import Klar.Locale as Locale
import Page.Ticket.Wanted as Wanted exposing (Wanted)
import Test exposing (Test, describe, test)


before : Wanted
before =
    { status = "open", waitingOn = "", priority = "normal", queue = 1, assignee = Nothing, tags = [ 3 ], topic = Nothing }


suite : Test
suite =
    describe "a change on top of somebody else's"
        [ test "only the field the person changed is written" <|
            \_ ->
                Wanted.onTop { before = before, mine = { before | priority = "urgent" } } { before | assignee = Just 2, tags = [ 1, 3 ], status = "pending", waitingOn = "customer", topic = Just 4, queue = 2 }
                    |> Expect.equal { status = "pending", waitingOn = "customer", priority = "urgent", queue = 2, assignee = Just 2, tags = [ 1, 3 ], topic = Just 4 }
        , test "tags are added and taken away one by one" <|
            \_ ->
                Wanted.onTop { before = before, mine = { before | tags = [ 5 ] } } { before | tags = [ 1, 3 ] }
                    |> .tags
                    |> Expect.equal [ 1, 5 ]
        , test "the field both changed takes the person's value" <|
            \_ ->
                Wanted.onTop { before = before, mine = { before | assignee = Just 7 } } { before | assignee = Just 2 }
                    |> .assignee
                    |> Expect.equal (Just 7)
        , test "a status the person moved is kept, an empty one is the ticket's own" <|
            \_ ->
                [ { before | status = "solved" }, { before | status = "" } ]
                    |> List.map (\mine -> Wanted.onTop { before = before, mine = mine } { before | status = "pending", waitingOn = "vendor" } |> (\w -> ( w.status, w.waitingOn )))
                    |> Expect.equal [ ( "solved", "" ), ( "pending", "vendor" ) ]
        , test "the fields that differ are named as the server names them" <|
            \_ ->
                Wanted.changed before { before | assignee = Just 2, tags = [ 1, 3 ] }
                    |> Expect.equal [ "assigneeId", "tags" ]
        , test "a day on a chart axis is written the reader's way" <|
            \_ ->
                List.map (\l -> Fmt.day l "2026-11-10") [ Locale.en, Locale.nb ]
                    |> Expect.equal [ "10 Nov", "10. nov." ]
        ]
