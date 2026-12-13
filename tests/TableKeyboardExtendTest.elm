module TableKeyboardExtendTest exposing (suite)

{-| The keys of a data grid that `Klar.Table` takes from the grid pattern and from
file managers (audit 17):

  - Shift+ArrowUp and Shift+ArrowDown move and extend the selection, and a step back
    towards the row picked last shrinks it;
  - Ctrl+Home and Ctrl+End go to the first and the last row;
  - the live region names every column of a multi-column sort;
  - the row count of a group is written in the table's language.

-}

import Expect
import Html.Attributes as Attr
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Table.Texts as Texts
import Support.Ids as Ids
import Support.Orders as Orders exposing (Msg(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.Table grid keys and announcements"
        [ extendTests
        , firstLastTests
        , announcementTests
        ]


start : Table.State String
start =
    Table.init "orders"


rowDomId : Int -> String
rowDomId index =
    "orders-row-" ++ String.fromInt index


{-| A key on the row at this index, given to `update`.
-}
keyOn : List (Table.Attribute String Orders.Order Msg) -> { shift : Bool, ctrl : Bool } -> Int -> String -> Table.State String -> Result String (Table.State String)
keyOn attributes modifiers index key state =
    Orders.render attributes state
        |> Query.fromHtml
        |> Query.find [ Selector.id (rowDomId index) ]
        |> Event.simulate (Orders.keyDownWith modifiers (rowDomId index) key)
        |> Event.toResult
        |> Result.map (\msg -> Orders.applyMsg msg state)


shift : { shift : Bool, ctrl : Bool }
shift =
    { shift = True, ctrl = False }


ctrl : { shift : Bool, ctrl : Bool }
ctrl =
    { shift = False, ctrl = True }


{-| Does the row at this index hold the tab stop of the rows (the focus went there)?
-}
focused : List (Table.Attribute String Orders.Order Msg) -> Int -> Table.State String -> Bool
focused attributes index state =
    Orders.render attributes state
        |> Query.fromHtml
        |> Query.find [ Selector.id (rowDomId index) ]
        |> Query.has [ Selector.attribute (Attr.tabindex 0) ]
        |> Orders.passes


extendTests : Test
extendTests =
    let
        selectable =
            [ Table.selectable ]

        selected =
            Result.map (Table.selectedIds Ids.strings)
    in
    describe "Shift+ArrowUp and Shift+ArrowDown"
        [ test "from a row that is not selected: this row and the next" <|
            \_ ->
                keyOn selectable shift 1 "ArrowDown" start
                    |> selected
                    |> Expect.equal (Ok [ "ORD-2002", "ORD-2003" ])
        , test "the focus moves with it" <|
            \_ ->
                keyOn selectable shift 0 "ArrowDown" start
                    |> Result.map (focused selectable 1)
                    |> Expect.equal (Ok True)
        , test "again: the range grows from the row picked first" <|
            \_ ->
                keyOn selectable shift 1 "ArrowDown" start
                    |> Result.andThen (keyOn selectable shift 2 "ArrowDown")
                    |> selected
                    |> Expect.equal (Ok [ "ORD-2002", "ORD-2003", "ORD-2004" ])
        , test "a step back towards the anchor shrinks the range" <|
            \_ ->
                keyOn selectable shift 1 "ArrowDown" start
                    |> Result.andThen (keyOn selectable shift 2 "ArrowDown")
                    |> Result.andThen (keyOn selectable shift 3 "ArrowUp")
                    |> selected
                    |> Expect.equal (Ok [ "ORD-2002", "ORD-2003" ])
        , test "and past the anchor it grows the other way" <|
            \_ ->
                keyOn selectable shift 2 "ArrowDown" start
                    |> Result.andThen (keyOn selectable shift 3 "ArrowUp")
                    |> Result.andThen (keyOn selectable shift 2 "ArrowUp")
                    |> selected
                    |> Expect.equal (Ok [ "ORD-2002", "ORD-2003" ])
        , test "upwards from a row selected with Space" <|
            \_ ->
                keyOn selectable { shift = False, ctrl = False } 4 " " start
                    |> Result.andThen (keyOn selectable shift 4 "ArrowUp")
                    |> Result.andThen (keyOn selectable shift 3 "ArrowUp")
                    |> selected
                    |> Expect.equal (Ok [ "ORD-2003", "ORD-2004", "ORD-2005" ])
        , test "a row that cannot be selected is passed over by the selection, not by the focus" <|
            \_ ->
                let
                    attributes =
                        selectable ++ [ Table.rowDisabled (\order -> order.number == "ORD-2002") ]
                in
                keyOn attributes shift 0 "ArrowDown" start
                    |> Result.map (\state -> ( Table.selectedIds Ids.strings state, focused attributes 1 state ))
                    |> Expect.equal (Ok ( [], True ))
        , test "a table without selection only moves" <|
            \_ ->
                let
                    attributes =
                        [ Table.onRowClick Opened ]
                in
                keyOn attributes shift 0 "ArrowDown" start
                    |> Result.map (\state -> ( Table.selectedIds Ids.strings state, focused attributes 1 state ))
                    |> Expect.equal (Ok ( [], True ))
        ]


firstLastTests : Test
firstLastTests =
    let
        attributes =
            [ Table.onRowClick Opened ]
    in
    describe "Ctrl+Home and Ctrl+End"
        [ test "Ctrl+End goes to the last row" <|
            \_ ->
                keyOn attributes ctrl 0 "End" start
                    |> Result.map (focused attributes 7)
                    |> Expect.equal (Ok True)
        , test "Ctrl+Home goes back to the first" <|
            \_ ->
                keyOn attributes ctrl 0 "End" start
                    |> Result.andThen (keyOn attributes ctrl 7 "Home")
                    |> Result.map (focused attributes 0)
                    |> Expect.equal (Ok True)
        , test "other Ctrl keys are still left to the browser" <|
            \_ ->
                keyOn attributes ctrl 0 "ArrowDown" start
                    |> Expect.err
        ]


announcementTests : Test
announcementTests =
    let
        liveRegion attributes text state =
            Orders.render attributes state
                |> Query.fromHtml
                |> Query.find [ Selector.attribute (Attr.attribute "role" "status"), Selector.attribute (Attr.attribute "aria-live" "polite") ]
                |> Query.has [ Selector.text text ]

        twoKeys =
            Table.setSort [ ( Table.columnId "city", Table.Ascending ), ( Table.columnId "total", Table.Descending ) ] start
    in
    describe "announcements"
        [ test "a multi-column sort names every column, in order" <|
            \_ -> liveRegion [ Table.multiSort ] "Sorted by City, ascending, then by Total, descending." twoKeys
        , test "in Norwegian too" <|
            \_ ->
                liveRegion [ Table.multiSort, Table.settings (Settings.withLocale Locale.nb Settings.default) ]
                    "Sortert etter City, stigende, deretter etter Total, synkende."
                    twoKeys
        , test "one column as before" <|
            \_ -> liveRegion [] "Sorted by Total, descending." (Table.setSort [ ( Table.columnId "total", Table.Descending ) ] start)
        , test "the row count of a group is formatted for the language" <|
            \_ ->
                ( (Texts.texts Locale.en).groupRows 1234, (Texts.texts Locale.en).groupRows 1 )
                    |> Expect.equal ( "1,234 rows", "1 row" )
        ]
