module Page.Gallery.Tables.Grouped exposing (Model, Msg, init, update, view)

{-| Gallery section: a table whose rows are grouped by a column. The orders are
made here, in the example, by a small deterministic generator.
-}

import Html exposing (Html)
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Table as Table
import Klar.Text as Text
import Page.Gallery.DataDisplay.Pretend as Pretend
import Page.Gallery.Tables.States as States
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
    , states : Table.State String
    , demo : States.Demo
    , lastKey : String
    }


init : Model
init =
    { table = Table.init "grouped-orders"
    , states = Table.init "grouped-states" |> Table.setPageSize 10
    , demo = States.init
    , lastKey = "Focus a row and press E or Delete."
    }


type Msg
    = TableMsg Table.Msg
    | StatesMsg Table.Msg
    | StateChosen String
    | Retry
    | RetryDone
    | EditOrder String
    | DeleteOrder String


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        TableMsg inner ->
            Table.update inner model.table
                |> Tuple.mapBoth (\table -> { model | table = table }) (Cmd.map TableMsg)

        StatesMsg inner ->
            Table.update inner model.states
                |> Tuple.mapBoth (\table -> { model | states = table }) (Cmd.map StatesMsg)

        StateChosen value ->
            ( { model | demo = States.choose value model.demo }, Cmd.none )

        Retry ->
            ( { model | demo = States.retrying model.demo }, Pretend.later RetryDone )

        RetryDone ->
            ( { model | demo = States.retryDone model.demo }, Cmd.none )

        EditOrder id ->
            ( { model | lastKey = "E: edit " ++ id }, Cmd.none )

        DeleteOrder id ->
            ( { model | lastKey = "Delete: delete " ++ id }, Cmd.none )



-- VIEW


orderIds : Ids String
orderIds =
    Ids.string


{-| The order of the statuses in the workflow, not the alphabet.
-}
statusRank : Order -> Int
statusRank row =
    case row.status of
        "Open" ->
            0

        "Packed" ->
            1

        "Late" ->
            2

        _ ->
            3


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
        "Table.groupBy puts the rows of a column under a group row each. Here the orders are grouped by status, in the order of the workflow (Table.groupOrder): collapse a group with its button or with ArrowLeft, open it with ArrowRight (on an open group ArrowRight goes to its first row, and ArrowLeft on a row back to its group). With Table.groupSubtotals each open group ends with a subtotal row of the footer sums; a collapsed group shows them on its group row. A page holds its rows and the group rows among them, and the group row is repeated at the top of a page that starts inside a group. Table.onKey gives the focused row keys of the application: E and Delete here."
        [ Doc.configuredExample playground
            [ "Table" ]
            { title = "Orders by status"
            , description = Just "60 orders, in the default page size. A page and the range text count the order rows; the group and subtotal rows come between them."
            , code = Just groupedCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ]))
                [ Table.view TableMsg
                    (Options.klarTable playground
                        (List.concat
                            [ Config.keep playground "Table" "columns" (Table.columns columns)
                            , [ Table.remote (Remote.Loaded orders) ]
                            , Config.keep playground "Table" "rowId" (Table.rowId orderIds .id)
                            , Config.keep playground "Table" "groupBy" (Table.groupBy (Table.columnId "status"))
                            , Config.keep playground "Table" "groupOrder" (Table.groupOrder statusRank)
                            , Config.keep playground "Table" "groupSubtotals" Table.groupSubtotals
                            , Config.keep playground
                                "Table"
                                "onKey"
                                (Table.onKey
                                    [ { keys = Shortcut.char 'e', label = "Edit", onPress = \row -> EditOrder row.id }
                                    , { keys = Shortcut.delete, label = "Delete", onPress = \row -> DeleteOrder row.id }
                                    , { keys = Shortcut.backspace, label = "Delete", onPress = \row -> DeleteOrder row.id }
                                    ]
                                )
                            , Config.keep playground "Table" "selectable" Table.selectable
                            , Config.keep playground "Table" "ariaLabel" (Table.ariaLabel "Orders, grouped by status")
                            , Config.keep playground "Table" "settings" (Table.settings (Settings.withLocale locale Settings.default))
                            ]
                        )
                    )
                    model.table
                , Text.secondary model.lastKey
                ]
            )
        , Doc.configuredExample playground
            [ "Table" ]
            { title = "Grouped, in every state"
            , description = Just ("The grouped table with a Remote in each of its six states. " ++ States.describe model.demo.mode)
            , code = Just statesCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
                [ States.pickerFor "tables-grouped-state" StateChosen model.demo.mode
                , Table.view StatesMsg
                    (Options.klarTable playground
                        (List.concat
                            [ Config.keep playground "Table" "columns" (Table.columns columns)
                            , [ Table.remote (States.remote locale model.demo [] (List.take 24 orders)) ]
                            , Config.keep playground "Table" "rowId" (Table.rowId orderIds .id)
                            , Config.keep playground "Table" "groupBy" (Table.groupBy (Table.columnId "status"))
                            , Config.keep playground "Table" "onRetry" (Table.onRetry Retry)
                            , Config.keep playground "Table" "onRefresh" (Table.onRefresh Retry)
                            , Config.keep playground "Table" "ariaLabel" (Table.ariaLabel "Orders, grouped by status, in every state")
                            , Config.keep playground "Table" "settings" (Table.settings (Settings.withLocale locale Settings.default))
                            ]
                        )
                    )
                    model.states
                ]
            )
        ]


statesCode : String
statesCode =
    """Table.view TableMsg
    [ Table.columns columns
    , Table.remote model.orders -- Loading, Failed, Loaded [], Remote.refresh, or old data:
                                -- Remote.refreshWith kept (Err problem) time
    , Table.onRetry Retry
    , Table.groupBy (Table.columnId "status")
    ]
    model.table"""


groupedCode : String
groupedCode =
    """Table.view TableMsg
    [ Table.columns columns
    , Table.remote model.orders
    , Table.rowId Ids.string .id
    , Table.groupBy (Table.columnId "status")
    , Table.groupOrder statusRank -- Open, Packed, Late, Shipped
    , Table.groupSubtotals -- the footer sums of each group, at its end
    , Table.onKey
        [ { keys = Shortcut.char 'e', label = "Edit", onPress = \\order -> EditOrder order.id }
        , { keys = Shortcut.delete, label = "Delete", onPress = \\order -> DeleteOrder order.id }
        , { keys = Shortcut.backspace, label = "Delete", onPress = \\order -> DeleteOrder order.id } -- a Mac's delete key
        ]
    , Table.selectable
    ]
    model.table"""
