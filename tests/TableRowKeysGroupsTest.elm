module TableRowKeysGroupsTest exposing (suite)

{-| `Table.onKey` (the application's keys on the focused row), `Table.groupOrder`,
`Table.groupSubtotals`, and a sort on a column that does not sort leaving the state.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.Locale
import Klar.Remote exposing (Remote(..))
import Klar.Settings
import Klar.Shortcut as Shortcut
import Klar.Table as Table
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type Msg
    = TableMsg Table.Msg
    | Edit String
    | Delete String
    | Open String


type alias Order =
    { id : String, status : String, rank : Int, total : Int }


orders : List Order
orders =
    [ Order "o1" "Open" 1 10, Order "o2" "Shipped" 2 5, Order "o3" "Open" 1 7, Order "o4" "Late" 0 1 ]


columns : List (Table.Column Order Msg)
columns =
    [ Table.text (Table.columnId "id") "Order" .id []
    , Table.text (Table.columnId "status") "Status" .status []
    , Table.int (Table.columnId "total") "Total" .total [ Table.footerSum ]
    ]


view : List (Table.Attribute String Order Msg) -> Table.State String -> Html Msg
view extra state =
    Table.view TableMsg
        ([ Table.columns columns
         , Table.remote (Loaded orders)
         , Table.rowId Ids.string .id
         , Table.ariaLabel "Orders"
         ]
            ++ extra
        )
        state


start : Table.State String
start =
    Table.init "orders"


keys : Table.Attribute String Order Msg
keys =
    Table.onKey
        [ { keys = Shortcut.char 'e', label = "Edit", onPress = \order -> Edit order.id }
        , { keys = Shortcut.delete, label = "Delete", onPress = \order -> Delete order.id }
        , { keys = Shortcut.enter, label = "Reserved", onPress = \order -> Open order.id }
        ]


{-| A keydown on the element with this id (the row itself, or a control in it).
-}
keyOn : String -> { key : String, code : String, shift : Bool, ctrl : Bool } -> ( String, Encode.Value )
keyOn targetId press =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string press.key )
            , ( "code", Encode.string press.code )
            , ( "ctrlKey", Encode.bool press.ctrl )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool press.shift )
            , ( "isComposing", Encode.bool False )
            , ( "keyCode", Encode.int 0 )
            , ( "target", Encode.object [ ( "id", Encode.string targetId ) ] )
            ]
        )


plain : String -> String -> { key : String, code : String, shift : Bool, ctrl : Bool }
plain key code =
    { key = key, code = code, shift = False, ctrl = False }


withCtrl : String -> String -> { key : String, code : String, shift : Bool, ctrl : Bool }
withCtrl key code =
    { key = key, code = code, shift = False, ctrl = True }


{-| The DOM id of the row that has the tab stop (the row the keys moved to).
-}
tabStop : Html Msg -> Query.Single Msg
tabStop html =
    html
        |> Query.fromHtml
        |> Query.find [ S.tag "tbody" ]
        |> Query.find [ S.tag "tr", S.class "klar-table__row", S.attribute (Attr.tabindex 0) ]


{-| Press a key on a row, apply the table's message, and draw the table again.
-}
pressAndDraw : (Table.State String -> Html Msg) -> Int -> { key : String, code : String, shift : Bool, ctrl : Bool } -> Table.State String -> Result String (Html Msg)
pressAndDraw draw index press state =
    draw state
        |> pressOnRow index press
        |> Result.map (apply state >> draw)


{-| The application's messages of these keys, pressed on the first row at these times (ms).
-}
pressTimed : List ( String, Float ) -> List Msg
pressTimed presses =
    let
        press ( name, at ) ( state, sent ) =
            view [ keys ] state
                |> row 0
                |> Event.simulate
                    (Event.custom "keydown"
                        (Encode.object
                            [ ( "key", Encode.string name )
                            , ( "ctrlKey", Encode.bool False )
                            , ( "metaKey", Encode.bool False )
                            , ( "altKey", Encode.bool False )
                            , ( "shiftKey", Encode.bool False )
                            , ( "timeStamp", Encode.float at )
                            , ( "target", Encode.object [ ( "id", Encode.string "orders-row-0" ) ] )
                            ]
                        )
                    )
                |> Event.toResult
                |> (\result ->
                        case result of
                            Ok (TableMsg inner) ->
                                ( Tuple.first (Table.update inner state), sent )

                            Ok msg ->
                                ( state, sent ++ [ msg ] )

                            Err _ ->
                                ( state, sent )
                   )
    in
    List.foldl press ( start, [] ) presses |> Tuple.second


row : Int -> Html Msg -> Query.Single Msg
row index html =
    html |> Query.fromHtml |> Query.find [ S.id ("orders-row-" ++ String.fromInt index) ]


pressOnRow : Int -> { key : String, code : String, shift : Bool, ctrl : Bool } -> Html Msg -> Result String Msg
pressOnRow index press html =
    row index html
        |> Event.simulate (keyOn ("orders-row-" ++ String.fromInt index) press)
        |> Event.toResult


apply : Table.State String -> Msg -> Table.State String
apply state msg =
    case msg of
        TableMsg inner ->
            Tuple.first (Table.update inner state)

        _ ->
            state


groupTitles : Html Msg -> Query.Multiple Msg
groupTitles html =
    html |> Query.fromHtml |> Query.findAll [ S.class "klar-table__group-row" ]


subtotalRows : Html Msg -> Query.Multiple Msg
subtotalRows html =
    html |> Query.fromHtml |> Query.findAll [ S.class "klar-table__subtotal-row" ]


lateLast : Order -> Int
lateLast order =
    if order.status == "Late" then
        1

    else
        0


grouped : List (Table.Attribute String Order Msg)
grouped =
    [ Table.groupBy (Table.columnId "status"), Table.groupSubtotals ]


suite : Test
suite =
    describe "Table row keys, group order and subtotals"
        [ describe "Table.onKey"
            [ test "a letter on the focused row sends its message with the row" <|
                \_ ->
                    view [ keys ] start
                        |> pressOnRow 1 (plain "e" "KeyE")
                        |> Expect.equal (Ok (Edit "o2"))
            , test "a letter matches whatever Caps Lock says" <|
                \_ ->
                    view [ keys ] start
                        |> pressOnRow 0 (plain "E" "KeyE")
                        |> Expect.equal (Ok (Edit "o1"))
            , test "a named key (Delete)" <|
                \_ ->
                    view [ keys ] start
                        |> pressOnRow 0 (plain "Delete" "Delete")
                        |> Expect.equal (Ok (Delete "o1"))
            , test "a key of the table's own (Enter) is reserved and not bound" <|
                \_ ->
                    view [ keys ] start
                        |> pressOnRow 0 (plain "Enter" "Enter")
                        |> Result.toMaybe
                        |> Expect.equal Nothing
            , test "the rows take the focus with onKey alone" <|
                \_ ->
                    view [ keys ] start
                        |> row 0
                        |> Query.has [ S.attribute (Attr.tabindex 0) ]
            , test "the row names its keys in aria-keyshortcuts, without the reserved one" <|
                \_ ->
                    view [ keys ] start
                        |> row 0
                        |> Query.has [ S.attribute (Attr.attribute "aria-keyshortcuts" "E Delete") ]
            , test "a key on the row's checkbox does not fire" <|
                \_ ->
                    view [ keys, Table.selectable ] start
                        |> row 0
                        |> Event.simulate (keyOn "some-checkbox" (plain "e" "KeyE"))
                        |> Event.toResult
                        |> Result.toMaybe
                        |> Expect.equal Nothing
            , test "a disabled row sends nothing and names no keys" <|
                \_ ->
                    let
                        html =
                            view [ keys, Table.rowDisabled (\order -> order.id == "o1") ] start
                    in
                    Expect.all
                        [ \_ -> html |> pressOnRow 0 (plain "e" "KeyE") |> Result.toMaybe |> Expect.equal Nothing
                        , \_ -> html |> row 0 |> Query.hasNot [ S.attribute (Attr.attribute "aria-keyshortcuts" "E Delete") ]
                        ]
                        ()
            , test "mod+a is the table's (reserved), mod+e is the application's" <|
                \_ ->
                    let
                        html =
                            view
                                [ Table.onKey
                                    [ { keys = Shortcut.mod (Shortcut.char 'a'), label = "All", onPress = \order -> Open order.id }
                                    , { keys = Shortcut.mod (Shortcut.char 'e'), label = "Edit", onPress = \order -> Edit order.id }
                                    ]
                                ]
                                start
                    in
                    Expect.all
                        [ \_ -> html |> pressOnRow 0 (withCtrl "a" "KeyA") |> Result.toMaybe |> Expect.equal Nothing
                        , \_ -> html |> pressOnRow 0 (withCtrl "e" "KeyE") |> Expect.equal (Ok (Edit "o1"))
                        ]
                        ()
            , test "the end of a shortcut of two keys is left to the page: g e does not edit" <|
                \_ ->
                    pressTimed [ ( "g", 1000 ), ( "e", 1200 ) ] |> Expect.equal []
            , test "e edits after a pause, and again after the sequence" <|
                \_ ->
                    ( pressTimed [ ( "g", 1000 ), ( "e", 2300 ) ], pressTimed [ ( "g", 1000 ), ( "e", 1200 ), ( "e", 1300 ) ] )
                        |> Expect.equal ( [ Edit "o1" ], [ Edit "o1" ] )
            , test "a named key works within a sequence" <|
                \_ ->
                    pressTimed [ ( "g", 1000 ), ( "Delete", 1200 ) ] |> Expect.equal [ Delete "o1" ]
            , test "a row the focus moved to starts afresh" <|
                \_ ->
                    pressTimed [ ( "g", 1000 ), ( "ArrowDown", 1100 ), ( "e", 1200 ) ] |> Expect.equal [ Edit "o1" ]
            , test "of two bindings for the same keys the first wins" <|
                \_ ->
                    view
                        [ Table.onKey
                            [ { keys = Shortcut.char 'e', label = "Edit", onPress = \order -> Edit order.id }
                            , { keys = Shortcut.char 'e', label = "Delete", onPress = \order -> Delete order.id }
                            ]
                        ]
                        start
                        |> pressOnRow 0 (plain "e" "KeyE")
                        |> Expect.equal (Ok (Edit "o1"))
            , test "a sequence of two keys is ignored" <|
                \_ ->
                    view [ Table.onKey [ { keys = Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'e' ], label = "Go", onPress = \order -> Open order.id } ] ] start
                        |> row 0
                        |> Query.hasNot [ S.attribute (Attr.attribute "aria-keyshortcuts" "G") ]
            , test "only the row with the tab stop names the keys" <|
                \_ ->
                    view [ keys ] start
                        |> row 1
                        |> Query.hasNot [ S.attribute (Attr.attribute "aria-keyshortcuts" "E Delete") ]
            , test "the table's own keys still work beside them" <|
                \_ ->
                    view [ keys ] start
                        |> pressOnRow 0 (plain "ArrowDown" "ArrowDown")
                        |> Result.map (\_ -> True)
                        |> Expect.equal (Ok True)
            ]
        , describe "Table.groupOrder"
            [ test "groups come by rank, not by name" <|
                \_ ->
                    let
                        html =
                            view [ Table.groupBy (Table.columnId "status"), Table.groupOrder (\order -> 2 - order.rank) ] start
                    in
                    Expect.all
                        [ \_ -> groupTitles html |> Query.index 0 |> Query.has [ S.text "Shipped" ]
                        , \_ -> groupTitles html |> Query.index 1 |> Query.has [ S.text "Open" ]
                        , \_ -> groupTitles html |> Query.index 2 |> Query.has [ S.text "Late" ]
                        ]
                        ()
            , test "groups of the same rank go by name" <|
                \_ ->
                    let
                        html =
                            -- Shipped and Open share rank 0, Late is 1
                            view [ Table.groupBy (Table.columnId "status"), Table.groupOrder lateLast ] start
                    in
                    Expect.all
                        [ \_ -> groupTitles html |> Query.index 0 |> Query.has [ S.text "Open" ]
                        , \_ -> groupTitles html |> Query.index 1 |> Query.has [ S.text "Shipped" ]
                        , \_ -> groupTitles html |> Query.index 2 |> Query.has [ S.text "Late" ]
                        ]
                        ()
            , test "without it the groups go by name" <|
                \_ ->
                    view [ Table.groupBy (Table.columnId "status") ] start
                        |> groupTitles
                        |> Query.index 0
                        |> Query.has [ S.text "Late" ]
            , test "the user's sort on the group column still wins" <|
                \_ ->
                    view [ Table.groupBy (Table.columnId "status"), Table.groupOrder (\order -> 2 - order.rank) ]
                        (Table.setSort [ ( Table.columnId "status", Table.Ascending ) ] start)
                        |> groupTitles
                        |> Query.index 0
                        |> Query.has [ S.text "Late" ]
            ]
        , describe "Table.groupSubtotals"
            [ test "each open group ends with a subtotal row of its footers" <|
                \_ ->
                    let
                        html =
                            view grouped start
                    in
                    Expect.all
                        [ \_ -> subtotalRows html |> Query.count (Expect.equal 3)
                        , \_ -> subtotalRows html |> Query.index 1 |> Query.has [ S.text "Subtotal: Open", S.text "17" ]
                        , \_ -> subtotalRows html |> Query.index 1 |> Query.has [ S.attribute (Attr.attribute "aria-level" "2") ]
                        ]
                        ()
            , test "the subtotal row comes right after the group's last row" <|
                \_ ->
                    -- # Late, o4, Subtotal Late, # Open ...
                    view grouped start
                        |> row 2
                        |> Query.has [ S.class "klar-table__subtotal-row", S.text "Subtotal: Late" ]
            , test "an open group row leaves its aggregates to the subtotal row" <|
                \_ ->
                    view grouped start
                        |> groupTitles
                        |> Query.index 1
                        |> Query.hasNot [ S.text "17" ]
            , test "with a footer on the first column the open group row draws no empty aggregate beside the name" <|
                \_ ->
                    let
                        html =
                            view (grouped ++ [ Table.columns (List.reverse columns) ]) start

                        inline =
                            Query.findAll [ S.class "klar-table__group-aggregate--inline" ]
                    in
                    Expect.all
                        [ \_ -> groupTitles html |> Query.index 1 |> inline |> Query.count (Expect.equal 0)
                        , \_ -> subtotalRows html |> Query.index 1 |> inline |> Query.first |> Query.has [ S.text "17" ]
                        ]
                        ()
            , test "a collapsed group has no subtotal row and shows its aggregates on its group row" <|
                \_ ->
                    let
                        collapsed =
                            view grouped start
                                |> groupTitles
                                |> Query.index 1
                                |> Event.simulate (keyOn "orders-row-3" (plain "ArrowLeft" "ArrowLeft"))
                                |> Event.toResult
                                |> Result.map (apply start)
                    in
                    case collapsed of
                        Ok state ->
                            Expect.all
                                [ \_ -> subtotalRows (view grouped state) |> Query.count (Expect.equal 2)
                                , \_ -> groupTitles (view grouped state) |> Query.index 1 |> Query.has [ S.text "17" ]
                                ]
                                ()

                        Err problem ->
                            Expect.fail problem
            , test "in Norwegian it is Delsum" <|
                \_ ->
                    view (grouped ++ [ Table.settings (Klar.Settings.withLocale Klar.Locale.nb Klar.Settings.default) ]) start
                        |> subtotalRows
                        |> Query.index 1
                        |> Query.has [ S.text "Delsum: Open" ]
            , test "no subtotal rows without a footer" <|
                \_ ->
                    view (grouped ++ [ Table.columns (List.take 2 columns) ]) start
                        |> subtotalRows
                        |> Query.count (Expect.equal 0)
            , test "subtotal rows are not counted as rows of a page" <|
                \_ ->
                    let
                        sized =
                            Table.setPageSize 2 start
                    in
                    Expect.all
                        [ -- # Late, o4, Subtotal Late, # Open, o1
                          \_ -> subtotalRows (view grouped sized) |> Query.count (Expect.equal 1)
                        , -- # Open (again), o3, Subtotal Open, # Shipped, o2, Subtotal Shipped
                          \_ -> subtotalRows (view grouped (Table.setPage 2 sized)) |> Query.count (Expect.equal 2)
                        ]
                        ()
            , test "ArrowLeft on a subtotal row moves the focus to its group row" <|
                \_ ->
                    -- # Late, o4, = Late, # Open (3), o1, o3, = Open (6), ...
                    pressAndDraw (view grouped) 6 (plain "ArrowLeft" "ArrowLeft") start
                        |> Result.map (tabStop >> Query.has [ S.id "orders-row-3", S.class "klar-table__group-row" ])
                        |> Result.withDefault (Expect.fail "no message")
            , test "End lands on the last row, a subtotal row" <|
                \_ ->
                    pressAndDraw (view grouped) 0 (plain "End" "End") start
                        |> Result.map (tabStop >> Query.has [ S.id "orders-row-9", S.class "klar-table__subtotal-row", S.text "Subtotal: Shipped" ])
                        |> Result.withDefault (Expect.fail "no message")
            , test "PageDown can land on a subtotal row" <|
                \_ ->
                    -- ten rows down from the first, as far as the last (index 9)
                    pressAndDraw (view grouped) 0 (plain "PageDown" "PageDown") start
                        |> Result.map (tabStop >> Query.has [ S.id "orders-row-9", S.class "klar-table__subtotal-row" ])
                        |> Result.withDefault (Expect.fail "no message")
            , test "Space and Enter on a subtotal row do nothing" <|
                \_ ->
                    Expect.all
                        [ \_ -> view (grouped ++ [ Table.selectable ]) start |> pressOnRow 2 (plain " " "Space") |> Result.toMaybe |> Expect.equal Nothing
                        , \_ -> view grouped start |> pressOnRow 2 (plain "Enter" "Enter") |> Result.toMaybe |> Expect.equal Nothing
                        ]
                        ()
            , test "a page that ends on a group's last row keeps its subtotal; the next page starts at the next group row" <|
                \_ ->
                    let
                        sized =
                            Table.setPageSize 1 start

                        second =
                            view grouped (Table.setPage 2 sized)
                    in
                    Expect.all
                        [ -- # Late, o4, = Late
                          \_ -> subtotalRows (view grouped sized) |> Query.count (Expect.equal 1)
                        , -- # Open, o1 (no group row repeated, no subtotal)
                          \_ -> second |> row 0 |> Query.has [ S.class "klar-table__group-row", S.text "Open" ]
                        , \_ -> groupTitles second |> Query.count (Expect.equal 1)
                        , \_ -> subtotalRows second |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "a server table does not group, so it has no subtotal rows" <|
                \_ ->
                    view (grouped ++ [ Table.server { total = Just 4 } ]) start
                        |> subtotalRows
                        |> Query.count (Expect.equal 0)
            ]
        , describe "a sort on a column that does not sort"
            [ test "server mode: the table's next message drops it from query" <|
                \_ ->
                    let
                        sorted =
                            Table.setSort [ ( Table.columnId "id", Table.Descending ) ] start

                        attributes =
                            [ Table.server { total = Just 4 }, Table.sortableColumns [ Table.columnId "total" ], Table.selectable ]
                    in
                    view attributes sorted
                        |> pressOnRow 0 (plain "ArrowDown" "ArrowDown")
                        |> Result.map (apply sorted >> Table.query >> .sort)
                        |> Expect.equal (Ok [])
            , test "client mode, with unsortable: the same" <|
                \_ ->
                    let
                        sorted =
                            Table.setSort [ ( Table.columnId "status", Table.Ascending ), ( Table.columnId "total", Table.Descending ) ] start

                        attributes =
                            [ Table.columns
                                [ Table.text (Table.columnId "id") "Order" .id []
                                , Table.text (Table.columnId "status") "Status" .status [ Table.unsortable ]
                                , Table.int (Table.columnId "total") "Total" .total []
                                ]
                            , Table.selectable
                            ]
                    in
                    view attributes sorted
                        |> pressOnRow 0 (plain "ArrowDown" "ArrowDown")
                        |> Result.map (apply sorted >> Table.sort)
                        |> Expect.equal (Ok [ ( Table.columnId "total", Table.Descending ) ])
            , test "it is not announced" <|
                \_ ->
                    view [ Table.sortableColumns [ Table.columnId "total" ] ]
                        (Table.setSort [ ( Table.columnId "id", Table.Descending ) ] start)
                        |> Query.fromHtml
                        |> Query.hasNot [ S.text "Sorted by Order" ]
            , test "before any message, the header draws the remaining sort as the primary one" <|
                \_ ->
                    let
                        html =
                            view [ Table.sortableColumns [ Table.columnId "total" ], Table.multiSort ]
                                (Table.setSort [ ( Table.columnId "id", Table.Descending ), ( Table.columnId "total", Table.Ascending ) ] start)
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> html |> Query.findAll [ S.tag "th", S.attribute (Attr.attribute "aria-sort" "ascending") ] |> Query.count (Expect.equal 1)
                        , \_ -> html |> Query.findAll [ S.tag "th", S.attribute (Attr.attribute "aria-sort" "descending") ] |> Query.count (Expect.equal 0)
                        , \_ -> html |> Query.has [ S.text "Sorted by Total, ascending" ]
                        ]
                        ()
            , test "before any message, a sort on an unsortable group column does not order the groups" <|
                \_ ->
                    view
                        [ Table.columns
                            [ Table.text (Table.columnId "id") "Order" .id []
                            , Table.text (Table.columnId "status") "Status" .status [ Table.unsortable ]
                            ]
                        , Table.groupBy (Table.columnId "status")
                        ]
                        (Table.setSort [ ( Table.columnId "status", Table.Descending ) ] start)
                        |> groupTitles
                        |> Query.index 0
                        |> Query.has [ S.text "Late" ]
            , test "a sort on a sortable column stays" <|
                \_ ->
                    let
                        sorted =
                            Table.setSort [ ( Table.columnId "total", Table.Descending ) ] start
                    in
                    view [ Table.selectable ] sorted
                        |> pressOnRow 0 (plain "ArrowDown" "ArrowDown")
                        |> Result.map (apply sorted >> Table.sort)
                        |> Expect.equal (Ok [ ( Table.columnId "total", Table.Descending ) ])
            ]
        ]
