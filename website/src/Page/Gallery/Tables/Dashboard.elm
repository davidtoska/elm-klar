module Page.Gallery.Tables.Dashboard exposing (Model, Msg, init, update, view)

{-| Gallery section: a dashboard inside a table, with `Table.progress` for a percentage
and `Table.trend` for a short series per row. The warehouses are made here.
-}

import Html exposing (Html)
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Table as Table
import Showcase.Config as Config
import Showcase.Doc as Doc
import Showcase.Options as Options



-- ROWS


type alias Warehouse =
    { code : String
    , city : String
    , fill : Float
    , picked : Float
    , orders : List Float
    }


warehouses : List Warehouse
warehouses =
    [ { code = "OSL-1", city = "Oslo", fill = 82, picked = 64, orders = [ 120, 132, 128, 141, 150, 147, 162 ] }
    , { code = "BGO-1", city = "Bergen", fill = 47, picked = 91, orders = [ 80, 76, 71, 69, 74, 66, 60 ] }
    , { code = "TRD-1", city = "Trondheim", fill = 99.6, picked = 38, orders = [ 40, 44, 52, 49, 58, 63, 61 ] }
    , { code = "SVG-1", city = "Stavanger", fill = 15, picked = 100, orders = [ 33, 33, 35, 34, 36, 35, 37 ] }
    , { code = "KRS-1", city = "Kristiansand", fill = 0 / 0, picked = 72, orders = [] }
    , { code = "TOS-1", city = "Tromsø", fill = 63, picked = 5, orders = [ 12, 18, 9, 22, 15, 27, 19 ] }
    ]



-- MODEL


type alias Model =
    { table : Table.State String }


init : Model
init =
    { table = Table.init "dashboard-warehouses" }


type Msg
    = TableMsg Table.Msg


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        TableMsg inner ->
            Table.update inner model.table
                |> Tuple.mapBoth (\table -> { model | table = table }) (Cmd.map TableMsg)



-- VIEW


warehouseIds : Ids String
warehouseIds =
    Ids.string


columns : List (Table.Column Warehouse msg)
columns =
    [ Table.text (Table.columnId "code") "Warehouse" .code [ Table.width 120 ]
    , Table.text (Table.columnId "city") "City" .city []
    , Table.progress (Table.columnId "fill") "Fill rate" .fill [ Table.filterRange, Table.footerAverage ]
    , Table.progress (Table.columnId "picked") "Picked today" .picked []
    , Table.trend (Table.columnId "orders") "Orders, last 7 days" .orders [ Table.width 140 ]
    ]


view : Config.Config -> Locale -> Model -> Html Msg
view playground locale model =
    Doc.configuredSection playground
        [ "Table" ]
        "Dashboards in a table"
        "Table.progress draws a percentage from 0 to 100, the unit of Progress.value, as a small bar with its text (clamped, rounded down, NaN as a dash that sorts last); the same number sorts, filters, sums up in the footers and goes to the CSV export. Table.trend draws each row's numbers as a sparkline that screen readers hear as a summary; it exports the numbers. Both keep their colors from the theme, in dark mode and in Windows high contrast."
        [ Doc.configuredExample playground
            [ "Table" ]
            { title = "Warehouses"
            , description = Just "Sort by fill rate: Kristiansand has no reading and stays last. Filter it from 50 to 90 (percent), read the average in the footer, and export: 82 for 82 %, and the seven numbers of each trend."
            , code = Just dashboardCode
            }
            (Table.view TableMsg
                (Options.klarTable playground
                    (List.concat
                        [ Config.keep playground "Table" "columns" (Table.columns columns)
                        , [ Table.remote (Remote.Loaded warehouses) ]
                        , Config.keep playground "Table" "rowId" (Table.rowId warehouseIds .code)
                        , Config.keep playground "Table" "exportCsv" (Table.exportCsv "warehouses.csv")
                        , Config.keep playground "Table" "ariaLabel" (Table.ariaLabel "Warehouses")
                        , Config.keep playground "Table" "settings" (Table.settings (Settings.withLocale locale Settings.default))
                        ]
                    )
                )
                model.table
            )
        ]


dashboardCode : String
dashboardCode =
    """Table.view TableMsg
    [ Table.columns
        [ Table.text (Table.columnId "code") "Warehouse" .code []
        , Table.progress (Table.columnId "fill") "Fill rate" .fill [ Table.footerAverage ]
        , Table.trend (Table.columnId "orders") "Orders, last 7 days" .orders []
        ]
    , Table.remote model.warehouses
    , Table.rowId Ids.string .code
    , Table.exportCsv "warehouses.csv"
    , Table.settings model.settings
    ]
    model.table"""
