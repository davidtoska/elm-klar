module Page.Gallery.Tables.Grouped exposing (Model, Msg, init, update, view)

{-| Gallery section: a table whose rows are grouped by a column. The orders are
made here, in the example, by a small deterministic generator.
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


type alias Order =
    { id : String
    , customer : String
    , status : String
    , total : Float
    }


orders : List Order
orders =
    List.range 1 60 |> List.map order


order : Int -> Order
order n =
    { id = "SO-" ++ String.fromInt (1000 + n)
    , customer = pick customers (n * 7 + n // 3)
    , status = pick statuses (n * 5 + n // 4)
    , total = toFloat (modBy 90000 (n * 7919 + 1301)) / 100 + 20
    }


pick : List String -> Int -> String
pick choices seed =
    List.drop (modBy (List.length choices) seed) choices |> List.head |> Maybe.withDefault ""


customers : List String
customers =
    [ "Northwind Traders", "Fabrikam", "Contoso", "Adventure Works", "Tailspin Toys", "Litware" ]


statuses : List String
statuses =
    [ "Open", "Packed", "Shipped", "Late" ]



-- MODEL


type alias Model =
    { table : Table.State String
    }


init : Model
init =
    { table = Table.init "grouped-orders" }


type Msg
    = TableMsg Table.Msg


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        TableMsg inner ->
            Table.update inner model.table
                |> Tuple.mapBoth (\table -> { model | table = table }) (Cmd.map TableMsg)



-- VIEW


orderIds : Ids String
orderIds =
    Ids.string


columns : List (Table.Column Order msg)
columns =
    [ Table.text (Table.columnId "id") "Order" .id [ Table.width 120 ]
    , Table.text (Table.columnId "customer") "Customer" .customer []
    , Table.text (Table.columnId "status") "Status" .status [ Table.width 140 ]
    , Table.float (Table.columnId "total") "Total" 2 .total [ Table.width 140, Table.footerSum ]
    ]


view : Config.Config -> Locale -> Model -> Html Msg
view playground locale model =
    Doc.configuredSection playground
        [ "Table" ]
        "Grouped rows"
        "Table.groupBy puts the rows of a column under a group row each. Here the orders are grouped by status: collapse a group with its button or with ArrowLeft, open it with ArrowRight. A page holds its rows and the group rows among them, and the group row is repeated at the top of a page that starts inside a group."
        [ Doc.configuredExample playground
            [ "Table" ]
            { title = "Orders by status"
            , description = Just "60 orders, in the default page size. The group rows count in the page and in the range text."
            , code = Just groupedCode
            }
            (Table.view TableMsg
                (Options.klarTable playground
                    (List.concat
                        [ Config.keep playground "Table" "columns" (Table.columns columns)
                        , [ Table.remote (Remote.Loaded orders) ]
                        , Config.keep playground "Table" "rowId" (Table.rowId orderIds .id)
                        , Config.keep playground "Table" "groupBy" (Table.groupBy (Table.columnId "status"))
                        , Config.keep playground "Table" "selectable" Table.selectable
                        , Config.keep playground "Table" "ariaLabel" (Table.ariaLabel "Orders, grouped by status")
                        , Config.keep playground "Table" "settings" (Table.settings (Settings.withLocale locale Settings.default))
                        ]
                    )
                )
                model.table
            )
        ]


groupedCode : String
groupedCode =
    """Table.view TableMsg
    [ Table.columns columns
    , Table.remote model.orders
    , Table.rowId Ids.string .id
    , Table.groupBy (Table.columnId "status")
    , Table.selectable
    ]
    model.table"""
