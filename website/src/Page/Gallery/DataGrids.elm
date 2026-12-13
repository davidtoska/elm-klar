module Page.Gallery.DataGrids exposing (Model, Msg, init, subscriptions, update, view)

{-| Gallery page: an editable grid of typed cells.

`Klar.DataGrid` draws the grid and keeps what the user typed. This page keeps the products,
writes `Grid.changes` into them on "Save" and tells the grid with `Grid.accept`.

-}

import Html exposing (Html)
import Klar
import Klar.Button as Button
import Klar.DataGrid as Grid
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings exposing (Settings)
import Klar.Text as Text
import Page.Gallery.DataDisplay.Pretend as Pretend
import Showcase.Config as Config
import Showcase.Doc as Doc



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
    , saved : Int
    }


type Msg
    = GridMsg Grid.Msg
    | LongGridMsg Grid.Msg
    | Save Settings
    | RevertAll
    | FocusCell String Grid.ColumnId
    | NoOp


init : ( Model, Cmd Msg )
init =
    ( { products = products, grid = Grid.init "price-list-grid", longGrid = Grid.init "long-grid", saved = 0 }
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

        Save settings ->
            let
                edited =
                    Grid.changes (attributes settings model.products) model.grid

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
                , grid = Grid.accept (attributes settings saved) model.grid
                , saved = List.length edited
              }
            , Cmd.none
            )

        RevertAll ->
            ( { model | grid = Grid.revertAll model.grid, saved = 0 }, Cmd.none )

        FocusCell row column ->
            ( model, Klar.focus (Grid.cellId Ids.string model.grid row column) NoOp )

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


attributes : Settings -> List Product -> List (Grid.Attribute String Product Msg)
attributes settings rows =
    [ Grid.ariaLabel "Price list"
    , Grid.settings settings
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded rows)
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



-- VIEW


view : Config.Config -> Settings -> Locale -> Model -> Html Msg
view playground settings _ model =
    let
        attrs =
            attributes settings model.products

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
                , description = Just "SKU is read-only. Discontinued is a disabled option: it is shown but cannot be chosen."
                , code = Just gridCode
                }
                (Layout.stack [ Layout.gap 3 ]
                    [ Grid.view GridMsg attrs model.grid
                    , Layout.row [ Layout.gap 2, Layout.wrap ]
                        [ Button.view [ Button.primary, Button.disabled (not (Grid.canSave attrs model.grid) || List.isEmpty edited), Button.onClick (Save settings) ] "Save"
                        , Button.view [ Button.secondary, Button.disabled (List.isEmpty edited && List.isEmpty problems), Button.onClick RevertAll ] "Revert all"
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
                , Text.paragraph "Enter or F2 (or a double click) edits the cell's text; a printable key starts with that key; Backspace starts with an empty text; Delete empties the cell at once. Read-only cells do not edit."
                , Text.paragraph "Shift+Arrow extends a range of cells from the cell where it started, and so does Shift+click; Mod+A selects every cell. Escape, a plain arrow, a plain click or editing ends the range."
                , Text.paragraph "Mod+C copies the range (or the cell) as tab-separated text, Mod+X cuts it (the editable cells are emptied), and Mod+V pastes from the focused cell or the top left cell of the range; one pasted value fills the range. Read-only cells and cells beyond the grid are skipped, and the status line says how many cells were pasted. Delete or Backspace on a range empties it. Each is one undo step (Mod+Z)."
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
        , Grid.money Money.nok priceColumn { header = "Price (NOK)", get = .price, set = \\value row -> { row | price = value } }
            |> Grid.required
        , Grid.number stockColumn { header = "Stock", get = .stock >> Maybe.map toFloat, set = \\value row -> { row | stock = Maybe.map round value } }
            |> Grid.whole
            |> Grid.range 0 100000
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
        ]
    ]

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

-- a problem: bring the user to the cell
FocusCell row column ->
    ( model, Klar.focus (Grid.cellId Ids.string model.grid row column) NoOp )"""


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
