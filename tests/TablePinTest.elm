module TablePinTest exposing (suite)

{-| Pinned columns: leading runs at the start, trailing runs at the end, the
offsets of each pinned cell from its edge, and the widths that make those
offsets exact.
-}

import Expect
import Html.Attributes as Attr
import Klar.Menu as Menu
import Klar.Table as Table
import Support.Orders as Orders exposing (Msg(..), Order)
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "Klar.Table pinned columns"
        [ start
        , end
        , both
        , table
        ]


state : Table.State String
state =
    Table.init "orders"


column : String -> String -> (Order -> String) -> List (Table.ColumnAttribute Order Msg) -> Table.Column Order Msg
column id title value attrs =
    Table.text (Table.columnId id) title value attrs


view : List (Table.Column Order Msg) -> List (Table.Attribute String Order Msg) -> Query.Single Msg
view cols attrs =
    Orders.render (Table.columns cols :: attrs) state |> Query.fromHtml


{-| The header cells of the data columns, in order (the select and menu header
cells are left out).
-}
headers : Query.Single Msg -> Query.Multiple Msg
headers html =
    html |> Query.findAll [ Selector.tag "th", Selector.attribute (Attr.scope "col") ]


style : String -> Selector
style text =
    Selector.attribute (Attr.attribute "style" text)


pinnedStart : Selector
pinnedStart =
    Selector.class "klar-table__cell--pinned"


pinnedEndCell : Selector
pinnedEndCell =
    Selector.class "klar-table__cell--pinned-end"


three : List (Table.ColumnAttribute Order Msg) -> List (Table.ColumnAttribute Order Msg) -> List (Table.ColumnAttribute Order Msg) -> List (Table.Column Order Msg)
three a b c =
    [ column "number" "Order" .number a
    , column "customer" "Customer" .customer b
    , column "city" "City" .city c
    , column "status" "Status" .status []
    ]


start : Test
start =
    describe "pinned"
        [ test "the first column alone keeps its place at the start, with no offset" <|
            \_ ->
                view (three [ Table.pinned ] [] []) []
                    |> headers
                    |> Query.index 0
                    |> Query.has [ pinnedStart, Selector.class "klar-table__cell--pin-edge", style "--_pin-left:0px" ]
        , test "two leading pinned columns: the second sits after the first, which keeps its width" <|
            \_ ->
                let
                    html =
                        view (three [ Table.pinned, Table.width 100 ] [ Table.pinned ] []) []
                in
                Expect.all
                    [ \h -> h |> headers |> Query.index 0 |> Query.has [ pinnedStart, style "--_pin-left:0px" ]
                    , \h -> h |> headers |> Query.index 0 |> Query.hasNot [ Selector.class "klar-table__cell--pin-edge" ]
                    , \h -> h |> headers |> Query.index 1 |> Query.has [ pinnedStart, Selector.class "klar-table__cell--pin-edge", style "--_pin-left:100px" ]
                    , \h -> h |> headers |> Query.index 2 |> Query.hasNot [ pinnedStart ]
                    ]
                    html
        , test "a pinned column with no width holds its minimum when another pinned column follows" <|
            \_ ->
                view (three [ Table.pinned, Table.minWidth 130 ] [ Table.pinned ] []) []
                    |> Expect.all
                        [ \h -> h |> headers |> Query.index 1 |> Query.has [ style "--_pin-left:130px" ]
                        , \h -> h |> Query.findAll [ Selector.tag "col" ] |> Query.index 0 |> Query.has [ style "width:130px" ]
                        ]
        , test "a pinned column after one that scrolls is not pinned" <|
            \_ ->
                view (three [] [ Table.pinned ] []) []
                    |> Query.findAll [ pinnedStart ]
                    |> Query.count (Expect.equal 0)
        , test "the select column comes first: the pinned columns are offset by it" <|
            \_ ->
                view (three [ Table.pinned, Table.width 100 ] [ Table.pinned ] []) [ Table.selectable ]
                    |> Query.find [ Selector.tag "th", Selector.containing [ Selector.text "Customer" ] ]
                    |> Query.has [ style "--_pin-left:140px" ]
        , test "the body cells carry the same offset as their header" <|
            \_ ->
                view (three [ Table.pinned, Table.width 100 ] [ Table.pinned ] []) []
                    |> Query.findAll [ Selector.tag "td", pinnedStart, style "--_pin-left:100px" ]
                    |> Query.count (Expect.equal 8)
        ]


end : Test
end =
    describe "pinnedEnd"
        [ test "the last column alone stays at the end, with no offset and the shadow on its inner side" <|
            \_ ->
                view [ column "number" "Order" .number [], column "customer" "Customer" .customer [], column "status" "Status" .status [ Table.pinnedEnd ] ] []
                    |> headers
                    |> Query.index 2
                    |> Query.has [ pinnedEndCell, Selector.class "klar-table__cell--pin-edge-end", style "--_pin-right:0px" ]
        , test "next to the row menu it is offset by the menu" <|
            \_ ->
                view [ column "number" "Order" .number [], column "customer" "Customer" .customer [], column "status" "Status" .status [ Table.pinnedEnd ] ]
                    [ Table.rowActions (\order -> [ Menu.item "Open" (Opened order) ]) ]
                    |> headers
                    |> Query.index 2
                    |> Query.has [ style "--_pin-right:48px" ]
        , test "two trailing columns: the outer keeps its width, the inner sits before it" <|
            \_ ->
                let
                    html =
                        view
                            [ column "number" "Order" .number []
                            , column "customer" "Customer" .customer []
                            , column "city" "City" .city [ Table.pinnedEnd ]
                            , column "status" "Status" .status [ Table.pinnedEnd, Table.width 110 ]
                            ]
                            []
                in
                Expect.all
                    [ \h -> h |> headers |> Query.index 3 |> Query.has [ pinnedEndCell, style "--_pin-right:0px" ]
                    , \h -> h |> headers |> Query.index 3 |> Query.hasNot [ Selector.class "klar-table__cell--pin-edge-end" ]
                    , \h -> h |> headers |> Query.index 2 |> Query.has [ pinnedEndCell, Selector.class "klar-table__cell--pin-edge-end", style "--_pin-right:110px" ]
                    , \h -> h |> headers |> Query.index 1 |> Query.hasNot [ pinnedEndCell ]
                    ]
                    html
        , test "a column that is pinnedEnd before one that scrolls is not pinned" <|
            \_ ->
                view (three [] [ Table.pinnedEnd ] []) []
                    |> Query.findAll [ pinnedEndCell ]
                    |> Query.count (Expect.equal 0)
        , test "the totals row cells are pinned too" <|
            \_ ->
                view [ column "number" "Order" .number [], Table.int (Table.columnId "items") "Items" .items [ Table.pinnedEnd, Table.footerSum ] ] []
                    |> Query.find [ Selector.tag "tfoot" ]
                    |> Query.findAll [ pinnedEndCell ]
                    |> Query.count (Expect.equal 1)
        ]


both : Test
both =
    describe "both ends"
        [ test "every column pinned to the end leaves the first to scroll" <|
            \_ ->
                view [ column "number" "Order" .number [ Table.pinnedEnd ], column "customer" "Customer" .customer [ Table.pinnedEnd ] ] []
                    |> Expect.all
                        [ headers >> Query.index 0 >> Query.hasNot [ pinnedEndCell ]
                        , headers >> Query.index 1 >> Query.has [ pinnedEndCell, style "--_pin-right:0px" ]
                        ]
        , test "every column pinned to the start leaves the last to scroll" <|
            \_ ->
                view [ column "number" "Order" .number [ Table.pinned ], column "customer" "Customer" .customer [ Table.pinned ] ] []
                    |> Expect.all
                        [ headers >> Query.index 0 >> Query.has [ pinnedStart ]
                        , headers >> Query.index 1 >> Query.hasNot [ pinnedStart ]
                        ]
        , test "a single column that is pinned stays pinned" <|
            \_ ->
                view [ column "number" "Order" .number [ Table.pinned ] ] []
                    |> headers
                    |> Query.index 0
                    |> Query.has [ pinnedStart ]
        , test "a column pinned at the start is not counted again at the end" <|
            \_ ->
                view [ column "number" "Order" .number [ Table.pinned ], column "customer" "Customer" .customer [ Table.pinnedEnd ] ] []
                    |> Expect.all
                        [ \h -> h |> headers |> Query.index 0 |> Query.has [ pinnedStart ]
                        , \h -> h |> Query.findAll [ pinnedEndCell ] |> Query.count (Expect.equal 0)
                        ]
        , test "the last of pinned and pinnedEnd given wins" <|
            \_ ->
                view (three [] [] [ Table.pinned, Table.pinnedEnd ]) []
                    |> headers
                    |> Query.index 2
                    |> Query.hasNot [ pinnedStart ]
        ]


table : Test
table =
    describe "the table"
        [ test "a table with columns pinned at the end says so, and gives the scroll area the width they cover" <|
            \_ ->
                view
                    [ column "number" "Order" .number []
                    , column "customer" "Customer" .customer []
                    , column "status" "Status" .status [ Table.pinnedEnd, Table.width 110 ]
                    ]
                    [ Table.rowActions (\order -> [ Menu.item "Open" (Opened order) ]) ]
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-table--pinned-end" ]
                        , Query.find [ Selector.class "klar-table__scroll" ] >> Query.has [ style "--_menu-w:48px;--_pin-end-w:158px" ]
                        ]
        , test "a table with nothing pinned at the end has no end class" <|
            \_ ->
                view (three [ Table.pinned ] [] []) []
                    |> Query.hasNot [ Selector.class "klar-table--pinned-end" ]
        ]
