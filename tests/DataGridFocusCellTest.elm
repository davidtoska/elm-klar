module DataGridFocusCellTest exposing (suite)

{-| `Klar.DataGrid.focusCell`: the application makes a cell the focused one, also before
the user has been in the grid; in a `virtual` grid the row is drawn wherever it is.
-}

import Expect
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Product =
    { sku : String, name : String, code : String }


products : List Product
products =
    List.map (\i -> { sku = "p" ++ String.fromInt i, name = "Item " ++ String.fromInt i, code = "" }) (List.range 1 3)


many : List Product
many =
    List.map (\i -> { sku = "p" ++ String.fromInt i, name = "Item " ++ String.fromInt i, code = "" }) (List.range 1 2000)


name : Grid.ColumnId
name =
    Grid.columnId "name"


code : Grid.ColumnId
code =
    Grid.columnId "code"


attributesFor : List (Grid.Attribute String Product Grid.Msg) -> List Product -> List (Grid.Attribute String Product Grid.Msg)
attributesFor extra rows =
    [ Grid.ariaLabel "Products"
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded rows)
    , Grid.columns
        [ Grid.text name { header = "Product", get = .name, set = \v p -> { p | name = v } } |> Grid.pinned
        , Grid.text code { header = "Code", get = .code, set = \v p -> { p | code = v } }
        ]
    ]
        ++ extra


attributes : List (Grid.Attribute String Product Grid.Msg)
attributes =
    attributesFor [] products


start : Grid.State String
start =
    Grid.init "products"


focusedOf : Grid.State String -> Maybe ( String, String )
focusedOf state =
    Grid.focusedCell Ids.string state |> Maybe.map (\c -> ( c.row, Grid.columnName c.column ))


focusCell : String -> Grid.ColumnId -> Grid.State String -> Grid.State String
focusCell row column state =
    Tuple.first (Grid.focusCell attributes row column state)


press : { shift : Bool } -> String -> Grid.ColumnId -> String -> Grid.State String -> Result String (Grid.State String)
press mods row column key state =
    Grid.view identity attributes state
        |> Query.fromHtml
        |> Query.find [ S.id (Grid.cellId Ids.string state row column) ]
        |> Event.simulate
            (Event.custom "keydown"
                (Encode.object
                    [ ( "key", Encode.string key )
                    , ( "ctrlKey", Encode.bool False )
                    , ( "metaKey", Encode.bool False )
                    , ( "shiftKey", Encode.bool mods.shift )
                    , ( "altKey", Encode.bool False )
                    ]
                )
            )
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


type alias Line =
    { id : String, account : Maybe String, accountName : Maybe String, memo : String }


account : Grid.ColumnId
account =
    Grid.columnId "account"


memo : Grid.ColumnId
memo =
    Grid.columnId "memo"


{-| A journal with a `serverChoice` column, as in DataGridRemoteChoiceTest.
-}
journal : Remote (List (Select.Option String)) -> List (Grid.Attribute String Line Grid.Msg)
journal options =
    [ Grid.ariaLabel "Journal"
    , Grid.rowId Ids.string .id
    , Grid.remote
        (Remote.Loaded
            [ { id = "l1", account = Just "4000", accountName = Just "4000 Goods for resale", memo = "Order 1" }
            , { id = "l2", account = Just "6300", accountName = Just "6300 Rent", memo = "Order 2" }
            ]
        )
    , Grid.columns
        [ Grid.serverChoice Ids.string
            account
            { header = "Account"
            , options = options
            , get = \row -> Maybe.map2 Select.option row.account row.accountName
            , set = \picked row -> { row | account = Maybe.map Select.optionValue picked, accountName = Maybe.map Select.optionLabel picked }
            }
        , Grid.text memo { header = "Memo", get = .memo, set = \v row -> { row | memo = v } }
        ]
    ]


{-| Simulate an event on an element of the journal drawn with this answer, and apply it.
-}
onJournal : Remote (List (Select.Option String)) -> String -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
onJournal options domId event state =
    Grid.view identity (journal options) state
        |> Query.fromHtml
        |> Query.find [ S.id domId ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


enter : ( String, Encode.Value )
enter =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string "Enter" )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


suite : Test
suite =
    describe "Klar.DataGrid.focusCell"
        [ test "a grid never focused takes the cell: not the first (pinned) one" <|
            \_ ->
                focusCell "p1" code start
                    |> focusedOf
                    |> Expect.equal (Just ( "p1", "code" ))
        , test "the cell holds the grid's Tab stop" <|
            \_ ->
                Grid.view identity attributes (focusCell "p2" code start)
                    |> Query.fromHtml
                    |> Query.find [ S.id (Grid.cellId Ids.string start "p2" code) ]
                    |> Query.findAll [ S.class "klar-data-grid__clipboard" ]
                    |> Query.count (Expect.equal 1)
        , test "the next key moves from there" <|
            \_ ->
                focusCell "p1" code start
                    |> press { shift = False } "p1" code "ArrowDown"
                    |> Result.map focusedOf
                    |> Expect.equal (Ok (Just ( "p2", "code" )))
        , test "a range ends" <|
            \_ ->
                press { shift = True } "p1" name "ArrowDown" start
                    |> Result.map (focusCell "p3" code >> Grid.selection Ids.string)
                    |> Expect.equal (Ok Nothing)
        , test "an edit still open on another cell is kept as typed, as Tab keeps it" <|
            \_ ->
                press { shift = False } "p2" code "x" start
                    |> Result.map (focusCell "p3" code)
                    |> Result.map (\state -> ( Grid.editing Ids.string state, Grid.changes attributes state |> List.map (\c -> ( c.id, c.after.code )) ))
                    |> Expect.equal (Ok ( Nothing, [ ( "p2", "x" ) ] ))
        , test "a row, a column or a grid it does not know changes nothing" <|
            \_ ->
                let
                    before =
                        focusCell "p2" name start
                in
                Expect.all
                    [ \s -> focusCell "p9" code s |> focusedOf |> Expect.equal (Just ( "p2", "name" ))
                    , \s -> focusCell "p1" (Grid.columnId "price") s |> focusedOf |> Expect.equal (Just ( "p2", "name" ))
                    , \s -> Grid.focusCell (attributesFor [ Grid.remote Remote.Loading ] products) "p1" code s |> Tuple.first |> focusedOf |> Expect.equal (Just ( "p2", "name" ))
                    ]
                    before
        , test "a virtual grid draws a row far below what it shows, with the Tab stop in it" <|
            \_ ->
                let
                    virtualAttributes =
                        attributesFor [ Grid.virtual ] many

                    ( state, _ ) =
                        Grid.focusCell virtualAttributes "p1500" code start
                in
                Expect.all
                    [ \_ -> focusedOf state |> Expect.equal (Just ( "p1500", "code" ))
                    , \_ ->
                        Grid.view identity virtualAttributes state
                            |> Query.fromHtml
                            |> Query.find [ S.id (Grid.cellId Ids.string start "p1500" code) ]
                            |> Query.findAll [ S.class "klar-data-grid__clipboard" ]
                            |> Query.count (Expect.equal 1)
                    , \_ ->
                        -- the window of rows has moved to it: its neighbour is drawn too
                        Grid.view identity virtualAttributes state
                            |> Query.fromHtml
                            |> Query.findAll [ S.id (Grid.cellId Ids.string start "p1499" name) ]
                            |> Query.count (Expect.equal 1)
                    ]
                    ()
        , test "a virtual grid with a footer of totals draws and focuses the row too" <|
            \_ ->
                let
                    footed =
                        attributesFor
                            [ Grid.virtual
                            , Grid.columns
                                [ Grid.text name { header = "Product", get = .name, set = \v p -> { p | name = v } } |> Grid.pinned
                                , Grid.text code { header = "Code", get = .code, set = \v p -> { p | code = v } } |> Grid.footerCount
                                ]
                            ]
                            many

                    ( state, _ ) =
                        Grid.focusCell footed "p1800" code start
                in
                Grid.view identity footed state
                    |> Query.fromHtml
                    |> Query.find [ S.id (Grid.cellId Ids.string state "p1800" code) ]
                    |> Query.findAll [ S.class "klar-data-grid__clipboard" ]
                    |> Query.count (Expect.equal 1)
        , test "a grid without rowId changes nothing" <|
            \_ ->
                Grid.focusCell
                    [ Grid.ariaLabel "Products"
                    , Grid.remote (Remote.Loaded products)
                    , Grid.columns [ Grid.text code { header = "Code", get = .code, set = \v p -> { p | code = v } } ]
                    ]
                    "p2"
                    code
                    start
                    |> Tuple.first
                    |> focusedOf
                    |> Expect.equal Nothing
        , test "a grid whose rows are kept across a refresh takes the cell" <|
            \_ ->
                Grid.focusCell (attributesFor [ Grid.remote (Remote.refresh (Remote.Loaded products)) ] products) "p3" code start
                    |> Tuple.first
                    |> focusedOf
                    |> Expect.equal (Just ( "p3", "code" ))
        , test "on the cell being edited the edit stays open, with its text" <|
            \_ ->
                press { shift = False } "p2" code "x" start
                    |> Result.map (focusCell "p2" code)
                    |> Result.map (\state -> ( Grid.editing Ids.string state |> Maybe.map (\c -> ( c.row, Grid.columnName c.column )), Grid.changes attributes state |> List.map (\c -> ( c.id, c.after.code )) ))
                    |> Expect.equal (Ok ( Just ( "p2", "code" ), [ ( "p2", "x" ) ] ))
        , test "an open edit of a serverChoice cell keeps the option its text named, as Tab does" <|
            \_ ->
                let
                    answer =
                        Remote.Loaded [ Select.option "1920" "1920 Operating bank account", Select.option "1500" "1500 Customers" ]

                    -- a later answer where "1920" starts two labels: only the kept option reads it
                    broader =
                        Remote.Loaded [ Select.option "1920" "1920 Operating bank account", Select.option "19200" "19200 Savings" ]
                in
                onJournal answer (Grid.cellId Ids.string start "l1" account) enter start
                    |> Result.andThen (onJournal answer (Grid.inputId Ids.string start "l1" account) (Event.input "1920"))
                    |> Result.map (Grid.focusCell (journal answer) "l2" memo >> Tuple.first)
                    |> Result.map
                        (\state ->
                            ( Grid.editing Ids.string state
                            , Grid.changes (journal broader) state |> List.map (\c -> ( c.id, c.after.account, c.after.accountName ))
                            )
                        )
                    |> Expect.equal (Ok ( Nothing, [ ( "l1", Just "1920", Just "1920 Operating bank account" ) ] ))
        ]
