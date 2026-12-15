module TableAddressedTest exposing (suite)

{-| A table's `update` acts only on messages of its own id. elm/virtual-dom can
route another component's message to a table (a form field's blur fired while a
patch removes it); in an `--optimize` build such a value reached `step` as a
`SortsPruned` with no inner message and threw `undefined.$`. The public message
now carries the table's id, and anything else is dropped.

These tests cover the id guard only: elm-test does not build with `--optimize`,
so they cannot reproduce the unboxing that made the crash.

-}

import Expect
import Klar.Table as Table
import Klar.Table.State as State
import Klar.Table.Types exposing (Addressed(..), Msg(..))
import Klar.Table.Update as Update
import Support.Orders as Orders exposing (sortButton, sortClick)
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Table messages are addressed to one table"
        [ test "a message with this table's id is applied" <|
            \_ ->
                Update.receive (Addressed "orders" (PageChanged 3)) (State.init "orders")
                    |> Tuple.first
                    |> State.page
                    |> Expect.equal 3
        , test "a message with another id leaves the state alone" <|
            \_ ->
                Update.receive (Addressed "customers" (PageChanged 3)) (State.init "orders")
                    |> Tuple.first
                    |> State.page
                    |> Expect.equal 1
        , test "a nested message for another table is dropped before it is unpacked" <|
            \_ ->
                Update.receive (Addressed "customers" (SortsPruned [] (PageChanged 4))) (State.init "orders")
                    |> Tuple.first
                    |> State.page
                    |> Expect.equal 1
        , test "a message from the view of one table does nothing to a state with another id" <|
            \_ ->
                case Orders.send [] (sortButton "Total") (sortClick False) (Table.init "orders") of
                    Ok (Orders.TableMsg msg) ->
                        Expect.equal
                            ( [], [ ( Table.columnId "total", Table.Ascending ) ] )
                            ( Table.sort (Tuple.first (Table.update msg (Table.init "invoices")))
                            , Table.sort (Tuple.first (Table.update msg (Table.init "orders")))
                            )

                    _ ->
                        Expect.fail "expected a table message"
        ]
