module TableLinkTest exposing (suite)

{-| `Table.link`: a text column whose cell is a real `<a href>` to a `Link.Target`.
The anchor, its address and its standalone look, a page on the web in a new tab,
an internal address that stays in the application, the dash of a blank text, `cell`
replacing the link, sorting, search (with the match highlighted in the link), the
text filter and the CSV export by the text, the one tab stop of the rows (also in a
virtual table), a click on the link that is not a row click, and the keys on the link.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Remote exposing (Remote(..))
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Table.Columns as Columns
import Klar.Table.CsvRows as CsvRows
import Klar.Table.Types exposing (Column(..), ColumnId(..))
import Support.Ids as Ids
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Customer =
    { id : String, name : String, website : String }


customers : List Customer
customers =
    [ { id = "c2", name = "Bergen Bakeri", website = "https://bakeri.example/" }
    , { id = "c1", name = "Aker Mat", website = "//evil.example/x" }
    , { id = "c3", name = "Christiania Kaffe", website = "https://kaffe.example/" }
    , { id = "c4", name = " ", website = "" }
    ]


type Msg
    = TableMsg Table.Msg
    | Opened String


name : Table.ColumnId
name =
    Table.columnId "name"


customerPage : Customer -> Link.Target
customerPage customer =
    Link.internal ("/customers/" ++ customer.id)


nameColumn : List (Table.ColumnAttribute Customer Msg) -> Table.Column Customer Msg
nameColumn attributes =
    Table.link name "Customer" { text = .name, target = customerPage } attributes


{-| The table of customers with this name column, and then the attributes of the
test.
-}
renderWith : Table.Column Customer Msg -> List (Table.Attribute String Customer Msg) -> Table.State String -> Html Msg
renderWith column attributes state =
    Table.view TableMsg
        ([ Table.columns [ column, Table.text (Table.columnId "id") "Id" .id [] ]
         , Table.remote (Loaded customers)
         , Table.rowId Ids.strings .id
         , Table.ariaLabel "Customers"
         ]
            ++ attributes
        )
        state


render : List (Table.Attribute String Customer Msg) -> Table.State String -> Html Msg
render =
    renderWith (nameColumn [ Table.filterText ])


{-| A table whose link column leads to the customer's website: through
`Link.external` when it is an address on the web, and through `Link.internal`
otherwise (so `//evil.example/x` stays a path of the application).
-}
websites : List (Table.Attribute String Customer Msg) -> Table.State String -> Html Msg
websites =
    renderWith
        (Table.link name
            "Customer"
            { text = .name
            , target = \customer -> Link.external customer.website |> Maybe.withDefault (Link.internal customer.website)
            }
            []
        )


start : Table.State String
start =
    Table.init "customers"


row : Int -> Html Msg -> Query.Single Msg
row index html =
    Query.fromHtml html |> Query.find [ Selector.id ("customers-row-" ++ String.fromInt index) ]


linkIn : Int -> Html Msg -> Query.Single Msg
linkIn index html =
    row index html |> Query.find [ Selector.tag "a" ]


attribute : String -> String -> Selector.Selector
attribute key value =
    Selector.attribute (Attr.attribute key value)


{-| The names in the links, from the top.
-}
linkTexts : List String -> Html Msg -> Expect.Expectation
linkTexts names html =
    Expect.all
        ((\h -> Query.fromHtml h |> Query.findAll [ Selector.class "klar-table__link" ] |> Query.count (Expect.equal (List.length names)))
            :: List.indexedMap (\i text -> \h -> linkIn i h |> Query.has [ Selector.text text ]) names
        )
        html


{-| A key pressed on the link of a row (marked `data-klar-row-control`): the event
bubbles to the row.
-}
keyOnLink : Bool -> String -> ( String, Encode.Value )
keyOnLink shift key =
    keyOn shift key (Encode.object [ ( "klarRowControl", Encode.string "link" ) ])


{-| A key pressed on an element of a cell that is not marked as a control of the
row, even if its class looks like the link's.
-}
keyOnLookalike : String -> ( String, Encode.Value )
keyOnLookalike key =
    keyOn False key (Encode.object [])


keyOn : Bool -> String -> Encode.Value -> ( String, Encode.Value )
keyOn shift key dataset =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool shift )
            , ( "defaultPrevented", Encode.bool False )
            , ( "target"
              , Encode.object
                    [ ( "id", Encode.string "" )
                    , ( "tagName", Encode.string "A" )
                    , ( "className", Encode.string "klar-link klar-link--standalone klar-table__link" )
                    , ( "dataset", dataset )
                    ]
              )
            ]
        )


{-| The menu key on the row or on its link: a `contextmenu` event with button 0.
-}
menuKey : Bool -> ( String, Encode.Value )
menuKey onLink =
    Event.custom "contextmenu"
        (Encode.object
            [ ( "button", Encode.int 0 )
            , ( "target"
              , Encode.object
                    [ ( "dataset"
                      , if onLink then
                            Encode.object [ ( "klarRowControl", Encode.string "link" ) ]

                        else
                            Encode.object []
                      )
                    ]
              )
            ]
        )


isTableMsg : Result String Msg -> Expect.Expectation
isTableMsg result =
    case result of
        Ok (TableMsg _) ->
            Expect.pass

        Ok (Opened _) ->
            Expect.fail "expected a table message, got the row click"

        Err problem ->
            Expect.fail ("expected a table message: " ++ problem)


suite : Test
suite =
    describe "Table.link"
        [ describe "the cell"
            [ test "is an anchor with the row's address and text" <|
                \_ ->
                    linkIn 0 (render [] start)
                        |> Expect.all
                            [ Query.has [ Selector.attribute (Attr.href "/customers/c2") ]
                            , Query.has [ Selector.text "Bergen Bakeri" ]
                            , Query.has [ Selector.class "klar-table__link" ]
                            ]
            , test "looks like a standalone Klar.Link" <|
                \_ ->
                    linkIn 0 (render [] start)
                        |> Query.has [ Selector.class "klar-link", Selector.class "klar-link--standalone" ]
            , test "an internal link opens in the same tab, unmarked" <|
                \_ ->
                    linkIn 0 (render [] start)
                        |> Expect.all
                            [ Query.hasNot [ attribute "target" "_blank" ]
                            , Query.findAll [ Selector.class "klar-sr-only" ] >> Query.count (Expect.equal 0)
                            , Query.findAll [ Selector.class "klar-link__external" ] >> Query.count (Expect.equal 0)
                            ]
            , test "is marked as a control of the row" <|
                \_ ->
                    linkIn 0 (render [] start)
                        |> Query.has [ attribute "data-klar-row-control" "link" ]
            , test "a page on the web opens in a new tab, safely, and says so" <|
                \_ ->
                    linkIn 0 (websites [] start)
                        |> Expect.all
                            [ Query.has [ Selector.attribute (Attr.href "https://bakeri.example/") ]
                            , Query.has [ attribute "target" "_blank" ]
                            , Query.has [ attribute "rel" "noopener noreferrer" ]
                            , Query.has [ Selector.class "klar-link__external" ]
                            , Query.find [ Selector.class "klar-sr-only" ] >> Query.has [ Selector.exactText " (opens in a new tab)" ]
                            ]
            , test "the new-tab text follows the table's language" <|
                \_ ->
                    linkIn 0 (websites [ Table.settings (Settings.withLocale Locale.nb Settings.default) ] start)
                        |> Query.find [ Selector.class "klar-sr-only" ]
                        |> Query.has [ Selector.exactText " (åpnes i en ny fane)" ]
            , test "an internal address from the data stays in the application" <|
                \_ ->
                    linkIn 1 (websites [] start)
                        |> Expect.all
                            [ Query.has [ Selector.attribute (Attr.href "/evil.example/x") ]
                            , Query.hasNot [ attribute "target" "_blank" ]
                            ]
            , test "a blank text is a dash with no link" <|
                \_ ->
                    row 3 (render [] start)
                        |> Expect.all
                            [ Query.has [ Selector.class "klar-table__empty" ]
                            , Query.findAll [ Selector.tag "a" ] >> Query.count (Expect.equal 0)
                            ]
            , test "cell replaces the link with your own HTML" <|
                \_ ->
                    row 0 (renderWith (nameColumn [ Table.cell (\customer -> Html.strong [] [ Html.text customer.name ]) ]) [] start)
                        |> Expect.all
                            [ Query.has [ Selector.tag "strong", Selector.containing [ Selector.text "Bergen Bakeri" ] ]
                            , Query.findAll [ Selector.tag "a" ] >> Query.count (Expect.equal 0)
                            ]
            , test "a disabled row keeps its link" <|
                \_ ->
                    linkIn 0 (render [ Table.rowDisabled (\_ -> True) ] start)
                        |> Query.has [ Selector.attribute (Attr.href "/customers/c2") ]
            ]
        , describe "the text"
            [ test "sorts, as a text column" <|
                \_ ->
                    render [] (Table.setSort [ ( name, Table.Ascending ) ] start)
                        |> linkTexts [ "Aker Mat", "Bergen Bakeri", "Christiania Kaffe" ]
            , test "sorts descending" <|
                \_ ->
                    render [] (Table.setSort [ ( name, Table.Descending ) ] start)
                        |> linkTexts [ "Christiania Kaffe", "Bergen Bakeri", "Aker Mat" ]
            , test "the search box finds it" <|
                \_ ->
                    render [ Table.searchable ] (Table.setSearch "kaffe" start)
                        |> linkTexts [ "Christiania" ]
            , test "the match is highlighted inside the link" <|
                \_ ->
                    linkIn 0 (render [ Table.searchable ] (Table.setSearch "kaffe" start))
                        |> Query.has [ Selector.tag "mark" ]
            , test "filterText filters by it" <|
                \_ ->
                    render [] (Table.setFilter name (Just (Table.Contains "mat")) start)
                        |> linkTexts [ "Aker Mat" ]
            , test "the CSV export writes the text, not the address" <|
                \_ ->
                    let
                        (Column column) =
                            Columns.link (ColumnId "name") "Customer" { text = .name, target = customerPage } []
                    in
                    CsvRows.csvText ';' [ column ] Locale.en (List.take 2 customers)
                        |> Expect.equal (String.join "\u{000D}\n" [ "Customer", "Bergen Bakeri", "Aker Mat" ])
            ]
        , describe "keyboard and clicks"
            [ test "in a table whose rows take focus, only the link of the active row is a tab stop" <|
                \_ ->
                    render [ Table.onRowClick (.id >> Opened) ] start
                        |> Expect.all
                            [ \h -> linkIn 0 h |> Query.hasNot [ Selector.attribute (Attr.tabindex -1) ]
                            , \h -> linkIn 1 h |> Query.has [ Selector.attribute (Attr.tabindex -1) ]
                            ]
            , test "in a virtual, selectable table too" <|
                \_ ->
                    render [ Table.virtual, Table.selectable ] start
                        |> Expect.all
                            [ \h -> linkIn 0 h |> Query.hasNot [ Selector.attribute (Attr.tabindex -1) ]
                            , \h -> linkIn 1 h |> Query.has [ Selector.attribute (Attr.tabindex -1) ]
                            ]
            , test "in a table whose rows do not take focus, every link is a tab stop" <|
                \_ ->
                    linkIn 1 (render [] start)
                        |> Query.hasNot [ Selector.attribute (Attr.tabindex -1) ]
            , test "a click on the link does not send onRowClick" <|
                \_ ->
                    row 0 (render [ Table.onRowClick (.id >> Opened) ] start)
                        |> Event.simulate (Event.custom "click" (Encode.object [ ( "target", Encode.object [ ( "tagName", Encode.string "A" ) ] ) ]))
                        |> Event.toResult
                        |> Expect.err
            , test "a click elsewhere on the row still sends onRowClick" <|
                \_ ->
                    row 0 (render [ Table.onRowClick (.id >> Opened) ] start)
                        |> Event.simulate (Event.custom "click" (Encode.object [ ( "target", Encode.object [ ( "tagName", Encode.string "TD" ) ] ) ]))
                        |> Event.toResult
                        |> Expect.equal (Ok (Opened "c2"))
            , test "Enter on the link is left to the browser, which follows it" <|
                \_ ->
                    row 0 (render [ Table.onRowClick (.id >> Opened) ] start)
                        |> Event.simulate (keyOnLink False "Enter")
                        |> Event.toResult
                        |> Expect.err
            , test "ArrowDown on the link moves to the next row" <|
                \_ ->
                    row 0 (render [ Table.onRowClick (.id >> Opened) ] start)
                        |> Event.simulate (keyOnLink False "ArrowDown")
                        |> Event.toResult
                        |> isTableMsg
            , test "End on the link moves to the last row" <|
                \_ ->
                    row 0 (render [ Table.onRowClick (.id >> Opened) ] start)
                        |> Event.simulate (keyOnLink False "End")
                        |> Event.toResult
                        |> isTableMsg
            , test "an element that only looks like the link (by its class) does not move" <|
                \_ ->
                    row 0 (render [ Table.onRowClick (.id >> Opened) ] start)
                        |> Event.simulate (keyOnLookalike "ArrowDown")
                        |> Event.toResult
                        |> Expect.err
            , test "in a selectable table, Shift+ArrowDown on the link extends the selection" <|
                \_ ->
                    row 0 (render [ Table.selectable ] start)
                        |> Event.simulate (keyOnLink True "ArrowDown")
                        |> Event.toResult
                        |> isTableMsg
            , test "in a selectable table, Space on the link is left to the browser" <|
                \_ ->
                    row 0 (render [ Table.selectable ] start)
                        |> Event.simulate (keyOnLink False " ")
                        |> Event.toResult
                        |> Expect.err
            , test "the menu key on the link is the browser's link menu, not the row's" <|
                \_ ->
                    row 0 (render [ Table.rowActions (\customer -> [ Menu.item "Open" (Opened customer.id) ]) ] start)
                        |> Event.simulate (menuKey True)
                        |> Event.toResult
                        |> Expect.err
            , test "the menu key on the row still opens the row's menu" <|
                \_ ->
                    row 0 (render [ Table.rowActions (\customer -> [ Menu.item "Open" (Opened customer.id) ]) ] start)
                        |> Event.simulate (menuKey False)
                        |> Event.toResult
                        |> isTableMsg
            ]
        ]
