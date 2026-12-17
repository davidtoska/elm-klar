module Page.Gallery.DataGrids exposing (Model, Msg, init, subscriptions, update, view)

{-| Gallery page: an editable grid of typed cells.

`Klar.DataGrid` draws the grid and keeps what the user typed. This page keeps the products,
writes `Grid.changes` into them on "Save" and tells the grid with `Grid.accept`.

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Button as Button
import Klar.DataGrid as Grid
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Page.Gallery.DataDisplay.Pretend as Pretend
import Process
import Showcase.Config as Config
import Showcase.Doc as Doc
import Task



-- DATA


statusIds : Ids.Ids Status
statusIds =
    Ids.list
        (\status ->
            case status of
                Active ->
                    "active"

                Paused ->
                    "paused"

                Discontinued ->
                    "discontinued"
        )
        [ Active, Paused, Discontinued ]


type Status
    = Active
    | Paused
    | Discontinued


type alias Product =
    { sku : String
    , name : String
    , price : Maybe Money
    , stock : Maybe Int
    , availableFrom : Maybe Date
    , status : Status
    }


product : String -> String -> Int -> Int -> ( Int, Int, Int ) -> Status -> Product
product sku name minor stock ( year, month, day ) status =
    { sku = sku
    , name = name
    , price = Money.fromMinor Money.nok minor
    , stock = Just stock
    , availableFrom = Date.fromParts year month day
    , status = status
    }


products : List Product
products =
    [ product "SKU-1001" "Pallet jack" 389900 14 ( 2027, 1, 15 ) Active
    , product "SKU-1002" "Safety gloves, 12 pairs" 24900 480 ( 2027, 1, 15 ) Active
    , product "SKU-1003" "Stretch film, 500 mm" 8950 1250 ( 2027, 2, 1 ) Active
    , product "SKU-1004" "Label printer" 219000 6 ( 2027, 3, 10 ) Paused
    , product "SKU-1005" "Shelf bin, blue" 3900 3200 ( 2027, 1, 15 ) Active
    , product "SKU-1006" "Barcode scanner" 129500 22 ( 2027, 4, 1 ) Paused
    , product "SKU-1007" "Packing tape, 6 rolls" 11900 760 ( 2027, 2, 15 ) Active
    , product "SKU-1008" "Wooden pallet, 1200 x 800" 14900 0 ( 2026, 6, 1 ) Discontinued
    ]


longProducts : List Product
longProducts =
    List.range 1 10000
        |> List.map
            (\n ->
                product
                    ("LNG-" ++ String.padLeft 5 '0' (String.fromInt n))
                    ("Product " ++ String.fromInt n)
                    (10000 + modBy 997 (n * 7919) * 100)
                    (modBy 1000 (n * 31))
                    ( 2027, 1, 15 )
                    Active
            )



-- MODEL


type alias Model =
    { products : List Product
    , grid : Grid.State String
    , longGrid : Grid.State String

    -- a long grid with a pinned column and a footer of totals
    , totalsGrid : Grid.State String
    , saved : Int

    -- the currency of the prices: the price column follows it (Grid.money model.currency),
    -- and the grid keeps what was typed and its undo history when it changes
    , currency : Money.Currency

    -- the grid that saves row by row: its rows, the save of each row (by SKU) and how
    -- many times each row was sent (the pretend server fails some first tries)
    , rowProducts : List Product
    , rowGrid : Grid.State String
    , saves : Dict String (Remote.Remote ())
    , attempts : Dict String Int

    -- the journal: its lines, and the accounts the pretend server found for the text
    -- being typed in an Account cell (and that text, to drop an old answer)
    , lines : List Line
    , journalGrid : Grid.State String
    , accounts : Remote.Remote (List (Select.Option String))
    , searchedFor : String
    }


type Msg
    = GridMsg Grid.Msg
    | LongGridMsg Grid.Msg
    | TotalsGridMsg Grid.Msg
    | Save Settings
    | RevertAll
    | SwitchCurrency
    | AllActive Settings
    | FocusCell String Grid.ColumnId
    | RowGridMsg Grid.Msg
    | SaveRows Settings
    | RetrySave Settings String
    | RowSaved Settings String (Result Remote.Problem Product)
    | JournalMsg Grid.Msg
    | RemoveLine String
    | AccountsFound String (List (Select.Option String))
    | NoOp


init : ( Model, Cmd Msg )
init =
    ( { products = products
      , grid = Grid.init "price-list-grid"
      , longGrid = Grid.init "long-grid"
      , totalsGrid = Grid.init "totals-grid"
      , saved = 0
      , currency = Money.nok
      , rowProducts = List.take 5 products
      , rowGrid = Grid.init "row-save-grid"
      , saves = Dict.empty
      , attempts = Dict.empty
      , lines = journalLines
      , journalGrid = Grid.init "journal-grid"
      , accounts = Remote.NotAsked
      , searchedFor = ""
      }
    , Cmd.none
    )


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.none



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.grid
            in
            ( { model | grid = grid }, Cmd.map GridMsg cmd )

        LongGridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.longGrid
            in
            ( { model | longGrid = grid }, Cmd.map LongGridMsg cmd )

        TotalsGridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.totalsGrid
            in
            ( { model | totalsGrid = grid }, Cmd.map TotalsGridMsg cmd )

        Save settings ->
            let
                edited =
                    Grid.changes (attributes settings model.currency model.products) model.grid

                saved =
                    List.map
                        (\row ->
                            edited
                                |> List.filter (\change -> change.id == row.sku)
                                |> List.head
                                |> Maybe.map .after
                                |> Maybe.withDefault row
                        )
                        model.products
            in
            ( { model
                | products = saved
                , grid = Grid.accept (attributes settings model.currency saved) model.grid
                , saved = List.length edited
              }
            , Cmd.none
            )

        SwitchCurrency ->
            -- the rows move to the new currency (the same amounts, relabelled); the grid
            -- state is untouched: typed prices are read in the new currency, undo still works
            let
                next =
                    if Money.currencyCode model.currency == "NOK" then
                        Money.eur

                    else
                        Money.nok
            in
            ( { model
                | currency = next
                , products = List.map (\row -> { row | price = row.price |> Maybe.andThen (Money.toMinor >> Money.fromMinor next) }) model.products
              }
            , Cmd.none
            )

        RevertAll ->
            ( { model | grid = Grid.revertAll model.grid, saved = 0 }, Cmd.none )

        AllActive settings ->
            -- typed text for every row, as if typed: checked, marked, one undo step
            ( { model | grid = Grid.setCells (attributes settings model.currency model.products) (List.map (\row -> { id = row.sku, column = statusColumn, text = "Active" }) model.products) model.grid }
            , Cmd.none
            )

        FocusCell row column ->
            ( model, Klar.focus (Grid.cellId Ids.string model.grid row column) NoOp )

        RowGridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.rowGrid
            in
            ( { model | rowGrid = grid }, Cmd.map RowGridMsg cmd )

        SaveRows settings ->
            -- every edited row is sent on its own; a row whose save is on its way is not
            -- sent twice, and the saves of the last round are dropped
            let
                edited =
                    Grid.changes (rowAttributes settings model) model.rowGrid
                        |> List.filter (\change -> not (Dict.get change.id model.saves |> Maybe.map onItsWay |> Maybe.withDefault False))
            in
            List.foldl (\change ( m, cmds ) -> sendRow settings change.after ( m, cmds )) ( { model | saves = Dict.filter (\_ save -> onItsWay save) model.saves }, [] ) edited
                |> Tuple.mapSecond Cmd.batch

        RetrySave settings sku ->
            -- the grid has moved the focus to the row's first cell; the failure stays on
            -- screen with its button busy until the answer comes. A row whose edits were
            -- taken back has nothing left to save
            case List.filter (\change -> change.id == sku) (Grid.changes (rowAttributes settings model) model.rowGrid) of
                [] ->
                    ( { model | saves = Dict.remove sku model.saves }, Cmd.none )

                changes ->
                    List.foldl (\change ( m, cmds ) -> sendRow settings change.after ( m, cmds )) ( model, [] ) changes
                        |> Tuple.mapSecond Cmd.batch

        RowSaved settings sku (Ok saved) ->
            let
                next =
                    { model
                        | saves = Dict.update sku (Maybe.map (\save -> Remote.settle save (Ok ()))) model.saves
                        , rowProducts =
                            List.map
                                (\row ->
                                    if row.sku == sku then
                                        saved

                                    else
                                        row
                                )
                                model.rowProducts
                    }
            in
            ( { next | rowGrid = Grid.accept (rowAttributes settings next) next.rowGrid }, Cmd.none )

        RowSaved _ sku (Err problem) ->
            ( { model | saves = Dict.update sku (Maybe.map (\save -> Remote.settle save (Err problem))) model.saves }, Cmd.none )

        RemoveLine id ->
            -- the grid removes nothing: take the line out of the rows, and give the focus back
            ( { model | lines = List.filter (\line -> line.id /= id) model.lines }
            , Cmd.map JournalMsg (Grid.focusAfterRemoval Ids.string model.journalGrid (List.map .id model.lines) id)
            )

        JournalMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.journalGrid

                next =
                    { model | journalGrid = grid }
            in
            -- the grid says what to search for, after a pause in the typing: ask the
            -- (pretend) server when it changed in the Account column
            if Grid.query accountColumn grid /= Grid.query accountColumn model.journalGrid then
                if Grid.query accountColumn grid == "" then
                    -- nothing to search for: no suggestions, and a late answer is dropped
                    ( { next | accounts = Remote.NotAsked, searchedFor = "" }, Cmd.map JournalMsg cmd )

                else
                    ( { next | accounts = Remote.refresh model.accounts, searchedFor = Grid.query accountColumn grid }
                    , Cmd.batch [ Cmd.map JournalMsg cmd, searchAccounts (Grid.query accountColumn grid) ]
                    )

            else
                ( next, Cmd.map JournalMsg cmd )

        AccountsFound text answer ->
            -- an answer to an older text is dropped
            if text == model.searchedFor then
                ( { model | accounts = Remote.settle model.accounts (Ok answer) }, Cmd.none )

            else
                ( model, Cmd.none )

        NoOp ->
            ( model, Cmd.none )



-- THE GRID


skuColumn : Grid.ColumnId
skuColumn =
    Grid.columnId "sku"


nameColumn : Grid.ColumnId
nameColumn =
    Grid.columnId "name"


priceColumn : Grid.ColumnId
priceColumn =
    Grid.columnId "price"


stockColumn : Grid.ColumnId
stockColumn =
    Grid.columnId "stock"


availableFromColumn : Grid.ColumnId
availableFromColumn =
    Grid.columnId "availableFrom"


statusColumn : Grid.ColumnId
statusColumn =
    Grid.columnId "status"


attributes : Settings -> Money.Currency -> List Product -> List (Grid.Attribute String Product Msg)
attributes settings currency rows =
    [ Grid.ariaLabel "Price list"
    , Grid.settings settings
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded rows)
    , Grid.columns
        [ Grid.text skuColumn { header = "SKU", get = .sku, set = \value row -> { row | sku = value } }
            |> Grid.readOnly
        , Grid.text nameColumn { header = "Product", get = .name, set = \value row -> { row | name = value } }
            |> Grid.required
        , Grid.money currency priceColumn { header = "Price (" ++ Money.currencyCode currency ++ ")", get = .price, set = \value row -> { row | price = value } }
            |> Grid.required
            |> Grid.readOnlyWhen (\row -> row.status == Discontinued)
            |> Grid.footerAverage
        , Grid.number stockColumn { header = "Stock", get = .stock >> Maybe.map toFloat, set = \value row -> { row | stock = Maybe.map round value } }
            |> Grid.whole
            |> Grid.range 0 100000
            |> Grid.footerSum
        , Grid.date availableFromColumn { header = "Available from", get = .availableFrom, set = \value row -> { row | availableFrom = value } }
        , Grid.choice statusIds
            statusColumn
            { header = "Status"
            , options =
                [ Select.option Active "Active"
                , Select.option Paused "Paused"
                , Select.option Discontinued "Discontinued" |> Select.disabledOption
                ]
            , get = .status >> Just
            , set = \value row -> { row | status = Maybe.withDefault row.status value }
            }
            |> Grid.readOnlyWhen (\row -> row.status == Discontinued)
        ]
    ]


{-| Sends one row to the pretend server: its save starts (`Remote.refresh`) and the
answer comes after a moment. The first try of SKU-1002 and SKU-1004 fails, as a busy
server would; Try again succeeds.
-}
onItsWay : Remote.Remote () -> Bool
onItsWay save =
    Remote.isLoading save || Remote.isRefreshing save


sendRow : Settings -> Product -> ( Model, List (Cmd Msg) ) -> ( Model, List (Cmd Msg) )
sendRow settings row ( model, cmds ) =
    let
        attempt =
            Dict.get row.sku model.attempts |> Maybe.withDefault 0 |> (+) 1

        answer =
            if attempt == 1 && List.member row.sku [ "SKU-1002", "SKU-1004" ] then
                Err (Remote.problem Remote.server |> Remote.withTitle "The warehouse system is busy" |> Remote.withDetail "Try again in a moment.")

            else
                Ok row
    in
    ( { model
        | saves = Dict.update row.sku (Maybe.withDefault Remote.NotAsked >> Remote.refresh >> Just) model.saves
        , attempts = Dict.insert row.sku attempt model.attempts
      }
    , (Process.sleep 1200 |> Task.perform (\_ -> RowSaved settings row.sku answer)) :: cmds
    )


rowAttributes : Settings -> Model -> List (Grid.Attribute String Product Msg)
rowAttributes settings model =
    [ Grid.ariaLabel "Price list saved row by row"
    , Grid.settings settings
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded model.rowProducts)
    , Grid.saves (\sku -> Dict.get sku model.saves |> Maybe.withDefault Remote.NotAsked)
    , Grid.onRetrySave (RetrySave settings)
    , Grid.columns
        [ Grid.text skuColumn { header = "SKU", get = .sku, set = \value row -> { row | sku = value } }
            |> Grid.readOnly
        , Grid.text nameColumn { header = "Product", get = .name, set = \value row -> { row | name = value } }
            |> Grid.required
        , Grid.money Money.nok priceColumn { header = "Price (NOK)", get = .price, set = \value row -> { row | price = value } }
            |> Grid.required
        ]
    ]


longAttributes : Settings -> List (Grid.Attribute String Product Msg)
longAttributes settings =
    [ Grid.ariaLabel "Long product list"
    , Grid.settings settings
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded longProducts)
    , Grid.virtual
    , Grid.columns
        [ Grid.text skuColumn { header = "SKU", get = .sku, set = \value row -> { row | sku = value } }
            |> Grid.readOnly
        , Grid.text nameColumn { header = "Product", get = .name, set = \value row -> { row | name = value } }
            |> Grid.required
        , Grid.money Money.nok priceColumn { header = "Price (NOK)", get = .price, set = \value row -> { row | price = value } }
            |> Grid.required
        , Grid.number stockColumn { header = "Stock", get = .stock >> Maybe.map toFloat, set = \value row -> { row | stock = Maybe.map round value } }
            |> Grid.whole
            |> Grid.range 0 100000
        ]
    ]


{-| Two thousand products in a virtual grid: SKU pinned, a footer of totals that stays
at the bottom of the box.
-}
totalsProducts : List Product
totalsProducts =
    List.take 2000 longProducts


totalsAttributes : Settings -> List (Grid.Attribute String Product Msg)
totalsAttributes settings =
    [ Grid.ariaLabel "Long product list with totals"
    , Grid.settings settings
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded totalsProducts)
    , Grid.virtual
    , Grid.columns
        [ Grid.text skuColumn { header = "SKU", get = .sku, set = \value row -> { row | sku = value } }
            |> Grid.readOnly
            |> Grid.pinned
        , Grid.text nameColumn { header = "Product", get = .name, set = \value row -> { row | name = value } }
            |> Grid.required
        , Grid.money Money.nok priceColumn { header = "Price (NOK)", get = .price, set = \value row -> { row | price = value } }
            |> Grid.required
            |> Grid.footerAverage
        , Grid.number stockColumn { header = "Stock", get = .stock >> Maybe.map toFloat, set = \value row -> { row | stock = Maybe.map round value } }
            |> Grid.whole
            |> Grid.range 0 100000
            |> Grid.footerSum
        , Grid.date availableFromColumn { header = "Available from", get = .availableFrom, set = \value row -> { row | availableFrom = value } }
        , Grid.text (Grid.columnId "note") { header = "Note", get = always "", set = \_ row -> row }
            |> Grid.readOnly
        ]
    ]



-- THE JOURNAL: two pinned leading columns, accounts searched on the server, a computed total


type alias Line =
    { id : String
    , account : Maybe String
    , accountName : Maybe String
    , description : String
    , quantity : Maybe Float
    , price : Maybe Float
    , department : String
    , project : String
    , due : Maybe Date
    }


journalLines : List Line
journalLines =
    List.map
        (\n ->
            { id = "Line " ++ String.fromInt n
            , account = Just "4000"
            , accountName = Just "4000 Goods for resale"
            , description = "Order " ++ String.fromInt (5100 + n)
            , quantity = Just (toFloat n)
            , price = Just (120 + toFloat n * 15)
            , department = "Warehouse"
            , project = "Spring range"
            , due = Date.fromParts 2027 3 n
            }
        )
        (List.range 1 6)


{-| The pretend server's chart of accounts: a few named ones and a long tail.
-}
allAccounts : List ( String, String )
allAccounts =
    [ ( "1500", "Customers" )
    , ( "1920", "Operating bank account" )
    , ( "1921", "Tax deduction account" )
    , ( "2400", "Suppliers" )
    , ( "3000", "Sales, taxable" )
    , ( "4000", "Goods for resale" )
    , ( "6300", "Rent" )
    , ( "6800", "Office supplies" )
    , ( "7140", "Travel" )
    ]
        ++ List.map (\n -> ( String.fromInt (8000 + n), "Other account " ++ String.fromInt n )) (List.range 1 300)


{-| The search of the pretend server: the first 20 accounts whose number or name has
the text, after a moment.
-}
searchAccounts : String -> Cmd Msg
searchAccounts text =
    let
        needle =
            String.toLower (String.trim text)

        found =
            allAccounts
                |> List.map (\( number, name ) -> ( number, number ++ " " ++ name ))
                |> List.filter (\( _, label ) -> String.contains needle (String.toLower label))
                |> List.take 20
                |> List.map (\( number, label ) -> Select.option number label)
    in
    Process.sleep 400 |> Task.perform (\_ -> AccountsFound text found)


lineColumn : Grid.ColumnId
lineColumn =
    Grid.columnId "line"


accountColumn : Grid.ColumnId
accountColumn =
    Grid.columnId "account"


journalAttributes : Settings -> Model -> List (Grid.Attribute String Line Msg)
journalAttributes settings model =
    [ Grid.ariaLabel "Journal lines"
    , Grid.settings settings
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded model.lines)
    , Grid.onRemove RemoveLine
    , Grid.columns
        [ Grid.text lineColumn { header = "Line", get = .id, set = \_ row -> row }
            |> Grid.readOnly
            |> Grid.pinned
        , Grid.serverChoice Ids.string
            accountColumn
            { header = "Account"
            , options = model.accounts
            , get = \row -> Maybe.map2 Select.option row.account row.accountName
            , set = \picked row -> { row | account = Maybe.map Select.optionValue picked, accountName = Maybe.map Select.optionLabel picked }
            }
            |> Grid.required
            |> Grid.pinned
        , Grid.text (Grid.columnId "description") { header = "Description", get = .description, set = \value row -> { row | description = value } }
        , Grid.number (Grid.columnId "quantity") { header = "Quantity", get = .quantity, set = \value row -> { row | quantity = value } }
            |> Grid.range 0 10000
        , Grid.number (Grid.columnId "price") { header = "Unit price", get = .price, set = \value row -> { row | price = value } }
        , Grid.computed (Grid.columnId "total")
            { header = "Total"
            , get = \row -> Maybe.map2 (*) row.quantity row.price |> Maybe.map (Format.decimal (Settings.locale settings) 2) |> Maybe.withDefault ""
            }
        , Grid.text (Grid.columnId "department") { header = "Department", get = .department, set = \value row -> { row | department = value } }
        , Grid.text (Grid.columnId "project") { header = "Project", get = .project, set = \value row -> { row | project = value } }
        , Grid.date (Grid.columnId "due") { header = "Due", get = .due, set = \value row -> { row | due = value } }
        ]
    ]



-- VIEW


view : Config.Config -> Settings -> Locale -> Model -> Html Msg
view playground settings _ model =
    let
        attrs =
            attributes settings model.currency model.products

        edited =
            Grid.changes attrs model.grid

        problems =
            Grid.problems attrs model.grid
    in
    Doc.configuredPage playground
        { title = "Data grid"
        , description = "An editable grid of typed cells, as in a spreadsheet: move with the keys, type to edit, and read the valid changes to save. The grid keeps what the user typed; the application keeps the rows."
        }
        [ Doc.configuredSection playground
            [ "DataGrid" ]
            "A price list"
            "Edit a price, a stock count, a date or a status, and use Save. Hold Shift with an arrow key, or Shift+click a cell, to select a range; Mod+A selects every cell and Escape ends the range. Copy, cut and paste work with a spreadsheet: paste a block of cells copied from Excel or Google Sheets, or copy a range and paste it elsewhere in the grid. Delete empties a range, and Mod+Z undoes a paste. Text that is not valid (an empty product, a stock of 1.5 or 200000) stays as typed and is listed below the grid."
            [ Doc.configuredExample playground
                [ "DataGrid" ]
                { title = "Price list"
                , description = Just "SKU is read-only, and so are the price and status of a discontinued product (readOnlyWhen). Discontinued is a disabled option: it is shown but cannot be chosen. A status can be typed by the start of its name (\"pa\" picks Paused). The footer shows the average price and the total stock as they are edited; ArrowDown from the last row (or Mod+End) reaches it, ArrowUp goes back. Set all to Active writes the status of every row as if typed (setCells): one undo step, the discontinued rows skipped. Pending changes follow the text of a cell being edited before Enter (Grid.changes reads it, so a save shortcut mid-edit saves it). Prices in EUR switches the currency of the price column (Grid.money model.currency): what was typed and the undo history stay, and a typed price is read in the new currency."
                , code = Just gridCode
                }
                (Layout.stack [ Layout.gap 3 ]
                    [ Grid.view GridMsg attrs model.grid
                    , Layout.row [ Layout.gap 2, Layout.wrap ]
                        [ Button.view [ Button.primary, Button.disabled (not (Grid.canSave attrs model.grid) || List.isEmpty edited), Button.onClick (Save settings) ] "Save"
                        , Button.view [ Button.secondary, Button.disabled (List.isEmpty edited && List.isEmpty problems), Button.onClick RevertAll ] "Revert all"
                        , Button.view [ Button.secondary, Button.onClick (AllActive settings) ] "Set all to Active"
                        , Button.view [ Button.secondary, Button.onClick SwitchCurrency ]
                            (if Money.currencyCode model.currency == "NOK" then
                                "Prices in EUR"

                             else
                                "Prices in NOK"
                            )
                        ]
                    , Text.strong "Selected range"
                    , Text.muted (selectionText (Grid.selection Ids.string model.grid))
                    , Text.strong "Pending changes"
                    , if List.isEmpty edited then
                        Text.muted
                            (if model.saved > 0 then
                                "Saved " ++ String.fromInt model.saved ++ " row(s)."

                             else
                                "No changes."
                            )

                      else
                        Layout.stack [ Layout.gap 1 ]
                            (List.map
                                (\change -> Text.text (change.id ++ ": " ++ String.join ", " (List.map Grid.columnName change.columns)))
                                edited
                            )
                    , Text.strong "Problems"
                    , if List.isEmpty problems then
                        Text.muted "No problems."

                      else
                        Layout.row [ Layout.gap 2, Layout.wrap ]
                            (List.map
                                (\problem ->
                                    Button.view
                                        [ Button.secondary, Button.small, Button.onClick (FocusCell problem.id problem.column) ]
                                        (problem.id ++ " / " ++ Grid.columnName problem.column ++ ": " ++ problem.problem)
                                )
                                problems
                            )
                    ]
                )
            ]
        , Doc.configuredSection playground
            [ "DataGrid" ]
            "A long grid"
            "Ten thousand products in one grid. Only the rows in view (and a few around them) are drawn, so the grid stays fast; Mod+End goes to the last row."
            [ Doc.configuredExample playground
                [ "DataGrid" ]
                { title = "Ten thousand products"
                , description = Just "Add Grid.virtual: the grid scrolls in a box with its header in view, and the rows are one line high."
                , code = Just longGridCode
                }
                (Grid.view LongGridMsg (longAttributes settings) model.longGrid)
            , Doc.configuredExample playground
                [ "DataGrid" ]
                { title = "Two thousand products with totals"
                , description = Just "Grid.virtual with Grid.pinned on SKU and a footer (footerAverage, footerSum): the footer row stays at the bottom of the box while the rows scroll under it, and SKU stays at the start while the grid scrolls sideways. ArrowDown from the last row (or Mod+End) reaches the footer."
                , code = Just totalsGridCode
                }
                (Grid.view TotalsGridMsg (totalsAttributes settings) model.totalsGrid)
            ]
        , Doc.configuredSection playground
            [ "DataGrid" ]
            "A wide grid with accounts from the server"
            "Journal lines with more columns than fit: the Line and Account columns are pinned and stay in view while the grid scrolls sideways. The Account column is searched on the server as you type (a pretend server with 309 accounts answers after a moment): type \"19\" or \"rent\" and pick from the suggestions, or type the start of one name (\"1920\" picks \"1920 Operating bank account\"). The status line says \"Searching…\" and \"No matches\". Total is computed from the quantity and the unit price as they are edited, before anything is saved. Each line ends in a Remove button: press Enter on it to take the line out; the focus moves to the next line's button."
            [ Doc.configuredExample playground
                [ "DataGrid" ]
                { title = "Journal lines"
                , description = Just "Grid.pinned on the first two columns (they stay side by side); Grid.serverChoice with the answer as options, searched when Grid.query accountColumn changes (Alt+Down asks again after a failed search); Grid.computed for the line total; Grid.onRemove for a Remove button on each line (Enter on it removes the line, and Grid.focusAfterRemoval moves the focus to the next one)."
                , code = Just journalCode
                }
                (Grid.view JournalMsg (journalAttributes settings model) model.journalGrid)
            ]
        , Doc.configuredSection playground
            [ "DataGrid" ]
            "Saving row by row"
            "Each edited row is sent on its own, and the grid shows how each save stands: a clock while saving, a check mark when saved, a warning mark when not saved, each with a word for screen readers. A row that was not saved is listed under the grid with the server's message and Try again, which moves the focus to the row; a polite status line counts the rows, and says the saved ones once the last answer is in. Here the pretend server turns down the first try of SKU-1002 and SKU-1004."
            [ Doc.configuredExample playground
                [ "DataGrid" ]
                { title = "Row saves"
                , description = Just "Grid.saves takes a Remote () per row id: start a save with Remote.refresh, end it with Remote.settle. Grid.onRetrySave is the message of Try again."
                , code = Just rowSaveCode
                }
                (Layout.stack [ Layout.gap 3 ]
                    [ Grid.view RowGridMsg (rowAttributes settings model) model.rowGrid
                    , Layout.row [ Layout.gap 2, Layout.wrap ]
                        [ Button.view
                            [ Button.primary
                            , Button.disabled (not (Grid.canSave (rowAttributes settings model) model.rowGrid) || List.isEmpty (Grid.changes (rowAttributes settings model) model.rowGrid))
                            , Button.onClick (SaveRows settings)
                            ]
                            "Save rows"
                        ]
                    ]
                )
            , Doc.configuredExample playground
                [ "DataGrid" ]
                { title = "Each state"
                , description = Just "Loading (saving), Loaded () (saved), Failed with a retryable problem (Try again) and Failed with a conflict (no Try again: the same request would fail the same way)."
                , code = Just "Grid.saves\n    (\\sku ->\n        Dict.get sku model.saves\n            |> Maybe.withDefault Remote.NotAsked\n    )\nGrid.onRetrySave RetrySave"
                }
                (Grid.view (\_ -> NoOp)
                    [ Grid.ariaLabel "Price list, each save state"
                    , Grid.settings settings
                    , Grid.rowId Ids.string .sku
                    , Grid.remote (Remote.Loaded (List.take 4 products))
                    , Grid.saves
                        (\sku ->
                            case sku of
                                "SKU-1001" ->
                                    Remote.Loading

                                "SKU-1002" ->
                                    Remote.Loaded ()

                                "SKU-1003" ->
                                    Remote.Failed (Remote.problem Remote.network)

                                "SKU-1004" ->
                                    Remote.Failed (Remote.problem Remote.conflict |> Remote.withDetail "Someone else changed the price. Reload the row and edit it again.")

                                _ ->
                                    Remote.NotAsked
                        )
                    , Grid.onRetrySave (\_ -> NoOp)
                    , Grid.columns
                        [ Grid.text skuColumn { header = "SKU", get = .sku, set = \value row -> { row | sku = value } }
                            |> Grid.readOnly
                        , Grid.text nameColumn { header = "Product", get = .name, set = \value row -> { row | name = value } }
                        ]
                    ]
                    (Grid.init "save-states-grid")
                )
            ]
        , Doc.configuredSection playground
            [ "DataGrid" ]
            "States"
            "The grid draws what the Remote says: a skeleton while loading, the error with Try again (sent as onRetry) when the request failed, a message when there are no rows, and the rows dimmed and busy while they are refreshed. What the user typed stays in the grid through all of them."
            [ Doc.configuredExample playground
                [ "DataGrid" ]
                { title = "Loading"
                , description = Just "Remote.Loading (and NotAsked) draw a skeleton of a few rows."
                , code = Just "Grid.remote Remote.Loading"
                }
                (stateGrid settings "loading-grid" Remote.Loading)
            , Doc.configuredExample playground
                [ "DataGrid" ]
                { title = "Failed"
                , description = Just "Remote.Failed draws the error and a Try again button that sends the message given to Grid.onRetry."
                , code = Just "Grid.remote (Remote.Failed (Remote.problem Remote.network))\nGrid.onRetry Retry"
                }
                (stateGrid settings "failed-grid" (Remote.Failed (Remote.problem Remote.network)))
            , Doc.configuredExample playground
                [ "DataGrid" ]
                { title = "Empty"
                , description = Just "Remote.Loaded [] says that there are no rows."
                , code = Just "Grid.remote (Remote.Loaded [])"
                }
                (stateGrid settings "empty-grid" (Remote.Loaded []))
            , Doc.configuredExample playground
                [ "DataGrid" ]
                { title = "Refreshing"
                , description = Just "Remote.refresh of loaded rows keeps them on screen, dimmed and busy, while the new answer is on its way."
                , code = Just "Grid.remote (Remote.refresh (Remote.Loaded rows))"
                }
                (stateGrid settings "refreshing-grid" (Remote.refresh (Remote.Loaded (List.take 4 products))))
            , Doc.configuredExample playground
                [ "DataGrid" ]
                { title = "Old data"
                , description = Just "The last refresh failed: the rows stay, with the time they were loaded and Try again (Grid.onRetry)."
                , code = Just "Grid.remote\n    (Remote.refreshWith previous (Err (Remote.problem Remote.network)) now)\nGrid.onRetry Retry"
                }
                (stateGrid settings "old-grid" (Pretend.old False (List.take 4 products)))
            ]
        , Doc.configuredSection playground
            [ "DataGrid" ]
            "Keys"
            ""
            [ Layout.stack [ Layout.gap 2 ]
                [ Text.paragraph "On a cell: the arrows move, Home and End go to the first and last cell of the row, Mod+Arrow to the edge of the grid, Mod+Home and Mod+End to the first and last cell, PageUp and PageDown ten rows."
                , Text.paragraph "Enter (without a range) or F2 (or a double click) edits the cell's text; a printable key starts with that key; Backspace starts with an empty text; Delete empties the cell at once. Read-only cells (a lock in their column's header) do not edit, and the status line says why (\"SKU is read-only.\")."
                , Text.paragraph "Shift+Arrow extends a range of cells from the cell where it started, and so does Shift+click; Mod+A selects every cell, Shift+Space the row and Mod+Space (Ctrl+Space, also on a Mac) the column, with the focus staying where it is and the status line saying how many cells are selected. Escape, a plain arrow or a plain click ends the range; editing the focused cell keeps it."
                , Text.paragraph "Press a cell with the mouse and drag to another cell to select the box between them; near the edge of the grid (or of the window) the drag scrolls it while the mouse moves. On a touch screen a tap focuses a cell and a second tap on it starts editing. With a range, Tab and Shift+Tab move across it and Enter and Shift+Enter down it, wrapping at its edges, also while editing in it (F2 or a printable key edits the focused cell), so the range stays until Escape."
                , Text.paragraph "Mod+D fills down: the top row of the range is written into the rows below it (a cell alone takes the row above). Mod+R fills right from the left column the same way. Read-only cells are skipped and counted (\"Filled 4 of 6 cells\"), and a fill is one undo step."
                , Text.paragraph "The fill handle is the pointer's way to fill: drag the small square in the corner of the range (or of the focused cell) down, up, left or right, and let go to fill the outlined cells, with the same rules as Mod+D and Mod+R. Two or more numbers, amounts or dates with one step go on as a series (1, 2 fills 3, 4, 5; 10, 20 fills 30); a single value and text repeat, and Mod held as you let go repeats instead of extending. A double click on the square fills down as far as the column beside the range has values. Each fill is one undo step, and Escape cancels the drag. It works with a finger too; from the keyboard, use Mod+D and Mod+R."
                , Text.paragraph "Mod+C copies the range (or the cell) as tab-separated text, Mod+X cuts it (the editable cells are emptied), and Mod+V pastes from the focused cell or the top left cell of the range; one pasted value fills the range. Read-only cells and cells beyond the grid are skipped, and the status line says how many cells were pasted. Delete or Backspace on a range empties it. Each is one undo step: Mod+Z undoes it and Mod+Y or Mod+Shift+Z redoes it."
                , Text.paragraph "While editing: Enter keeps the text and moves down (Shift+Enter up), Tab keeps it and moves right (Shift+Tab left), Escape puts back the text the cell had when editing started. Leaving the text box with the pointer keeps the text."
                ]
            ]
        ]


selectionText : Maybe { from : { row : String, column : Grid.ColumnId }, to : { row : String, column : Grid.ColumnId } } -> String
selectionText range =
    case range of
        Nothing ->
            "No range"

        Just { from, to } ->
            from.row ++ " / " ++ Grid.columnName from.column ++ " to " ++ to.row ++ " / " ++ Grid.columnName to.column


stateGrid : Settings -> String -> Remote.Remote (List Product) -> Html Msg
stateGrid settings id data =
    Grid.view (\_ -> NoOp)
        [ Grid.ariaLabel ("Price list, " ++ id)
        , Grid.settings settings
        , Grid.rowId Ids.string .sku
        , Grid.remote data
        , Grid.onRetry NoOp
        , Grid.columns
            [ Grid.text skuColumn { header = "SKU", get = .sku, set = \value row -> { row | sku = value } }
                |> Grid.readOnly
            , Grid.text nameColumn { header = "Product", get = .name, set = \value row -> { row | name = value } }
            , Grid.money Money.nok priceColumn { header = "Price (NOK)", get = .price, set = \value row -> { row | price = value } }
            ]
        ]
        (Grid.init id)


gridCode : String
gridCode =
    """type Msg
    = GridMsg Grid.Msg
    | Save
    | RevertAll
    | SwitchCurrency
    | AllActive
    | FocusCell String Grid.ColumnId

-- each column's id, made once (nameColumn, priceColumn ... likewise)
skuColumn : Grid.ColumnId
skuColumn =
    Grid.columnId "sku"

attributes : List Product -> List (Grid.Attribute String Product Msg)
attributes rows =
    [ Grid.ariaLabel "Price list"
    , Grid.settings model.settings
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded rows)
    , Grid.columns
        [ Grid.text skuColumn { header = "SKU", get = .sku, set = \\value row -> { row | sku = value } }
            |> Grid.readOnly
        , Grid.text nameColumn { header = "Product", get = .name, set = \\value row -> { row | name = value } }
            |> Grid.required
        -- the currency follows the model: the columns are read on every view
        , Grid.money model.currency priceColumn { header = "Price (" ++ Money.currencyCode model.currency ++ ")", get = .price, set = \\value row -> { row | price = value } }
            |> Grid.required
            |> Grid.readOnlyWhen (\\row -> row.status == Discontinued)
            |> Grid.footerAverage
        , Grid.number stockColumn { header = "Stock", get = .stock >> Maybe.map toFloat, set = \\value row -> { row | stock = Maybe.map round value } }
            |> Grid.whole
            |> Grid.range 0 100000
            |> Grid.footerSum
        , Grid.date availableFromColumn { header = "Available from", get = .availableFrom, set = \\value row -> { row | availableFrom = value } }
        , Grid.choice statusIds
            statusColumn
            { header = "Status"
            , options =
                [ Select.option Active "Active"
                , Select.option Paused "Paused"
                , Select.option Discontinued "Discontinued" |> Select.disabledOption
                ]
            , get = .status >> Just
            , set = \\value row -> { row | status = Maybe.withDefault row.status value }
            }
            |> Grid.readOnlyWhen (\\row -> row.status == Discontinued)
        ]
    ]

-- Set all to Active: written as if typed (checked, marked, one undo step; locked cells skipped)
AllActive ->
    ( { model | grid = Grid.setCells (attributes model.products) (List.map (\\row -> { id = row.sku, column = statusColumn, text = "Active" }) model.products) model.grid }
    , Cmd.none
    )

-- the view: the grid, Save (disabled while there is a problem) and Revert all
Grid.view GridMsg (attributes model.products) model.grid
Button.view [ Button.disabled (not (Grid.canSave (attributes model.products) model.grid)), Button.onClick Save ] "Save"

-- Save: write the valid changes into the rows, then tell the grid
Save ->
    let
        edited =
            Grid.changes (attributes model.products) model.grid

        saved =
            List.map (\\row -> edited |> List.filter (\\c -> c.id == row.sku) |> List.head |> Maybe.map .after |> Maybe.withDefault row) model.products
    in
    ( { model | products = saved, grid = Grid.accept (attributes saved) model.grid }, Cmd.none )

RevertAll ->
    ( { model | grid = Grid.revertAll model.grid }, Cmd.none )

-- another currency: the rows move to it, the grid state stays (typed text and undo kept)
SwitchCurrency ->
    let
        next =
            if Money.currencyCode model.currency == "NOK" then Money.eur else Money.nok
    in
    ( { model | currency = next, products = List.map (\\row -> { row | price = row.price |> Maybe.andThen (Money.toMinor >> Money.fromMinor next) }) model.products }
    , Cmd.none
    )

-- a problem: bring the user to the cell
FocusCell row column ->
    ( model, Klar.focus (Grid.cellId Ids.string model.grid row column) NoOp )"""


rowSaveCode : String
rowSaveCode =
    """-- model: saves : Dict String (Remote ()), by SKU, beside grid and products
type Msg
    = GridMsg Grid.Msg
    | SaveRows
    | RetrySave String
    | RowSaved String (Result Remote.Problem Product)

-- in the grid's attributes
, Grid.saves (\\sku -> Dict.get sku model.saves |> Maybe.withDefault Remote.NotAsked)
, Grid.onRetrySave RetrySave

SaveRows ->
    let
        -- a row whose save is on its way is not sent twice
        onItsWay save =
            Remote.isLoading save || Remote.isRefreshing save

        edited =
            Grid.changes (attributes model) model.grid
                |> List.filter (\\change -> not (Dict.get change.id model.saves |> Maybe.map onItsWay |> Maybe.withDefault False))
    in
    -- a new save starts afresh: only the saves on their way are kept
    ( { model | saves = List.foldl (\\change -> Dict.insert change.id Remote.Loading) (Dict.filter (\\_ save -> onItsWay save) model.saves) edited }
    , Cmd.batch (List.map (\\change -> saveRow change.after) edited)
    )

RetrySave sku ->
    -- the grid has moved the focus to the row's first cell
    case List.filter (\\change -> change.id == sku) (Grid.changes (attributes model) model.grid) of
        [] ->
            -- the old values were typed back: nothing is left to save
            ( { model | saves = Dict.remove sku model.saves }, Cmd.none )

        edited ->
            ( { model | saves = Dict.update sku (Maybe.map Remote.refresh) model.saves }
            , Cmd.batch (List.map (\\change -> saveRow change.after) edited)
            )

RowSaved sku (Ok saved) ->
    let
        next =
            { model
                | saves = Dict.update sku (Maybe.map (\\save -> Remote.settle save (Ok ()))) model.saves
                , products = List.map (\\p -> if p.sku == sku then saved else p) model.products
            }
    in
    -- the row holds the saved values now: the grid forgets its typed text
    ( { next | grid = Grid.accept (attributes next) next.grid }, Cmd.none )

RowSaved sku (Err problem) ->
    -- the server's message as Remote.withDetail; the typed text stays
    ( { model | saves = Dict.update sku (Maybe.map (\\save -> Remote.settle save (Err problem))) model.saves }, Cmd.none )"""


longGridCode : String
longGridCode =
    """-- the same attributes and column ids as any grid, plus Grid.virtual
Grid.view LongGridMsg
    [ Grid.ariaLabel "Long product list"
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded model.products) -- ten thousand rows
    , Grid.virtual
    , Grid.columns
        [ Grid.text skuColumn { header = "SKU", get = .sku, set = \\value row -> { row | sku = value } }
            |> Grid.readOnly
        , Grid.text nameColumn { header = "Product", get = .name, set = \\value row -> { row | name = value } }
        , Grid.money Money.nok priceColumn { header = "Price (NOK)", get = .price, set = \\value row -> { row | price = value } }
        , Grid.number stockColumn { header = "Stock", get = .stock >> Maybe.map toFloat, set = \\value row -> { row | stock = Maybe.map round value } }
            |> Grid.whole
        ]
    ]
    model.longGrid"""


totalsGridCode : String
totalsGridCode =
    """-- a virtual grid with a pinned column and a footer of totals
Grid.view TotalsGridMsg
    [ Grid.ariaLabel "Long product list with totals"
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded model.products) -- two thousand rows
    , Grid.virtual
    , Grid.columns
        [ Grid.text skuColumn { header = "SKU", get = .sku, set = \\value row -> { row | sku = value } }
            |> Grid.readOnly
            |> Grid.pinned
        , Grid.text nameColumn { header = "Product", get = .name, set = \\value row -> { row | name = value } }
        , Grid.money Money.nok priceColumn { header = "Price (NOK)", get = .price, set = \\value row -> { row | price = value } }
            |> Grid.footerAverage
        , Grid.number stockColumn { header = "Stock", get = .stock >> Maybe.map toFloat, set = \\value row -> { row | stock = Maybe.map round value } }
            |> Grid.whole
            |> Grid.footerSum
        , Grid.date availableFromColumn { header = "Available from", get = .availableFrom, set = \\value row -> { row | availableFrom = value } }
        ]
    ]
    model.totalsGrid"""


journalCode : String
journalCode =
    """-- model: { lines : List Line, journalGrid : Grid.State String
--        , accounts : Remote (List (Select.Option String)), searchedFor : String }
JournalMsg inner ->
    let
        ( grid, cmd ) =
            Grid.update inner model.journalGrid
    in
    if Grid.query accountColumn grid /= Grid.query accountColumn model.journalGrid then
        if Grid.query accountColumn grid == "" then
            -- nothing to search for: no suggestions, and a late answer is dropped
            ( { model | journalGrid = grid, accounts = Remote.NotAsked, searchedFor = "" }, Cmd.map JournalMsg cmd )

        else
            ( { model | journalGrid = grid, accounts = Remote.refresh model.accounts, searchedFor = Grid.query accountColumn grid }
            , Cmd.batch [ Cmd.map JournalMsg cmd, searchAccounts (Grid.query accountColumn grid) ]
            )

    else
        ( { model | journalGrid = grid }, Cmd.map JournalMsg cmd )

AccountsFound text answer ->
    -- an answer to an older text is dropped
    if text == model.searchedFor then
        ( { model | accounts = Remote.settle model.accounts (Ok answer) }, Cmd.none )

    else
        ( model, Cmd.none )

RemoveLine id ->
    -- the grid removes nothing: take the line out, and give the focus back
    ( { model | lines = List.filter (\\line -> line.id /= id) model.lines }
    , Cmd.map JournalMsg (Grid.focusAfterRemoval Ids.string model.journalGrid (List.map .id model.lines) id)
    )

-- in the attributes: Grid.onRemove RemoveLine

-- the columns
[ Grid.text lineColumn { header = "Line", get = .id, set = \\_ row -> row }
    |> Grid.readOnly
    |> Grid.pinned
, Grid.serverChoice Ids.string
    accountColumn
    { header = "Account"
    , options = model.accounts
    , get = \\row -> Maybe.map2 Select.option row.account row.accountName
    , set = \\picked row -> { row | account = Maybe.map Select.optionValue picked, accountName = Maybe.map Select.optionLabel picked }
    }
    |> Grid.required
    |> Grid.pinned
, Grid.number quantityColumn { header = "Quantity", get = .quantity, set = \\value row -> { row | quantity = value } }
, Grid.number priceColumn { header = "Unit price", get = .price, set = \\value row -> { row | price = value } }
, Grid.computed totalColumn
    { header = "Total"
    , get = \\row -> Maybe.map2 (*) row.quantity row.price |> Maybe.map (Format.decimal locale 2) |> Maybe.withDefault ""
    }
-- description, department, project and due likewise
]"""
