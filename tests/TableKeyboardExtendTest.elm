module TableKeyboardExtendTest exposing (suite)

{-| The keys of a data grid that `Klar.Table` takes from the grid pattern and from
file managers (audit 17):

  - Shift+ArrowUp and Shift+ArrowDown move and extend the selection, and a step back
    towards the row picked last shrinks it;
  - Shift+Home, Shift+End, Shift+PageUp and Shift+PageDown select the rows on the
    way, in a table of pages and in one that scrolls (whose target row may lie
    outside the rows drawn);
  - Ctrl+Home and Ctrl+End go to the first and the last row;
  - the live region names every column of a multi-column sort;
  - the row count of a group is written in the table's language.

-}

import Expect
import Html.Attributes as Attr
import Klar.Locale as Locale
import Klar.Remote exposing (Remote(..))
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
        , jumpTests
        , virtualJumpTests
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


{-| The second of two pages of four rows: ORD-2005 to ORD-2008.
-}
secondPage : Table.State String
secondPage =
    Table.setQuery { search = "", sort = [], filters = [], page = 2, pageSize = 4 } start


jumpTests : Test
jumpTests =
    let
        selectable =
            [ Table.selectable ]

        selected =
            Result.map (Table.selectedIds Ids.strings)
    in
    describe "Shift+Home, Shift+End, Shift+PageUp and Shift+PageDown in a table of pages"
        [ test "Shift+End selects from this row to the last row of the page" <|
            \_ ->
                keyOn selectable shift 1 "End" secondPage
                    |> selected
                    |> Expect.equal (Ok [ "ORD-2006", "ORD-2007", "ORD-2008" ])
        , test "and the focus goes to the last row" <|
            \_ ->
                keyOn selectable shift 1 "End" secondPage
                    |> Result.map (focused selectable 3)
                    |> Expect.equal (Ok True)
        , test "Shift+Home selects from this row to the first row of the page" <|
            \_ ->
                keyOn selectable shift 2 "Home" secondPage
                    |> selected
                    |> Expect.equal (Ok [ "ORD-2005", "ORD-2006", "ORD-2007" ])
        , test "Shift+PageDown goes no further than the last row" <|
            \_ ->
                keyOn selectable shift 0 "PageDown" secondPage
                    |> selected
                    |> Expect.equal (Ok [ "ORD-2005", "ORD-2006", "ORD-2007", "ORD-2008" ])
        , test "Shift+PageUp goes no further than the first row" <|
            \_ ->
                keyOn selectable shift 3 "PageUp" secondPage
                    |> selected
                    |> Expect.equal (Ok [ "ORD-2005", "ORD-2006", "ORD-2007", "ORD-2008" ])
        , test "from a selected row the range runs from the anchor, and shrinks again" <|
            \_ ->
                keyOn selectable { shift = False, ctrl = False } 1 " " secondPage
                    |> Result.andThen (keyOn selectable shift 1 "End")
                    |> Result.andThen (keyOn selectable shift 3 "Home")
                    |> selected
                    |> Expect.equal (Ok [ "ORD-2005", "ORD-2006" ])
        , test "a last row that cannot be selected gives way to the nearest one that can" <|
            \_ ->
                let
                    attributes =
                        selectable ++ [ Table.rowDisabled (\order -> order.number == "ORD-2008") ]
                in
                keyOn attributes shift 0 "End" secondPage
                    |> Result.map (\state -> ( Table.selectedIds Ids.strings state, focused attributes 3 state ))
                    |> Expect.equal (Ok ( [ "ORD-2005", "ORD-2006", "ORD-2007" ], True ))
        , test "a table without selection only moves" <|
            \_ ->
                let
                    attributes =
                        [ Table.onRowClick Opened ]
                in
                keyOn attributes shift 0 "End" secondPage
                    |> Result.map (\state -> ( Table.selectedIds Ids.strings state, focused attributes 3 state ))
                    |> Expect.equal (Ok ( [], True ))
        , test "without Shift the keys only move, as before" <|
            \_ ->
                keyOn selectable { shift = False, ctrl = False } 0 "End" secondPage
                    |> Result.map (\state -> ( Table.selectedIds Ids.strings state, focused selectable 3 state ))
                    |> Expect.equal (Ok ( [], True ))
        ]


{-| A table of 1000 rows that scrolls: ORD-3001 to ORD-4000.
-}
virtualAttributes : List (Table.Attribute String Orders.Order Msg)
virtualAttributes =
    [ Table.remote (Loaded (Orders.generated 1000)), Table.virtual, Table.selectable ]


virtualJumpTests : Test
virtualJumpTests =
    let
        count =
            Result.map (Table.selectedIds Ids.strings >> List.length)

        names =
            \from to ->
                List.range from to |> List.map (\n -> "ORD-" ++ String.fromInt (3001 + n))
    in
    describe "Shift+Home, Shift+End, Shift+PageUp and Shift+PageDown in a table that scrolls"
        [ test "Shift+End selects every row to the last, which is far outside the rows drawn" <|
            \_ ->
                keyOn virtualAttributes shift 0 "End" start
                    |> count
                    |> Expect.equal (Ok 1000)
        , test "and the focus is on the last row" <|
            \_ ->
                keyOn virtualAttributes shift 0 "End" start
                    |> Result.map (focused virtualAttributes 999)
                    |> Expect.equal (Ok True)
        , test "Shift+Home from the end selects back to the first row, also outside the window" <|
            \_ ->
                keyOn virtualAttributes ctrl 0 "End" start
                    |> Result.andThen (keyOn virtualAttributes shift 999 "Home")
                    |> count
                    |> Expect.equal (Ok 1000)
        , test "Shift+PageDown selects a screenful" <|
            \_ ->
                keyOn virtualAttributes shift 0 "PageDown" start
                    |> Result.map (Table.selectedIds Ids.strings)
                    |> Expect.equal (Ok (names 0 11))
        , test "Shift+PageUp selects a screenful upwards from the end" <|
            \_ ->
                keyOn virtualAttributes ctrl 0 "End" start
                    |> Result.andThen (keyOn virtualAttributes shift 999 "PageUp")
                    |> Result.map (Table.selectedIds Ids.strings)
                    |> Expect.equal (Ok (names 988 999))
        , test "Shift+End from the top and then Shift+Home from the bottom end with the whole range shrunk to one row" <|
            \_ ->
                keyOn virtualAttributes shift 0 "End" start
                    |> Result.andThen (keyOn virtualAttributes shift 999 "Home")
                    |> Result.map (Table.selectedIds Ids.strings)
                    |> Expect.equal (Ok [ "ORD-3001" ])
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
