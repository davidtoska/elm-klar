module DataGridComputedTest exposing (suite)

{-| `Klar.DataGrid.computed`: a read-only column drawn from the row as it is being
edited, so it follows the typed cells before anything is saved.
-}

import Expect
import Html.Attributes
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Remote as Remote
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Line =
    { id : String, quantity : Maybe Float, price : Maybe Float }


lines : List Line
lines =
    [ { id = "l1", quantity = Just 2, price = Just 10 }, { id = "l2", quantity = Just 1, price = Just 5 } ]


quantity : Grid.ColumnId
quantity =
    Grid.columnId "quantity"


total : Grid.ColumnId
total =
    Grid.columnId "total"


attributes : List (Grid.Attribute String Line Grid.Msg)
attributes =
    [ Grid.ariaLabel "Lines"
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded lines)
    , Grid.columns
        [ Grid.number quantity { header = "Quantity", get = .quantity, set = \v l -> { l | quantity = v } } |> Grid.range 0 100
        , Grid.number (Grid.columnId "price") { header = "Price", get = .price, set = \v l -> { l | price = v } }
        , Grid.computed total
            { header = "Total"
            , get = \l -> Maybe.map2 (*) l.quantity l.price |> Maybe.map String.fromFloat |> Maybe.withDefault ""
            }
        ]
    ]


start : Grid.State String
start =
    Grid.init "lines"


totalCell : String -> Grid.State String -> Query.Single Grid.Msg
totalCell row state =
    Grid.view identity attributes state
        |> Query.fromHtml
        |> Query.find [ S.id (Grid.cellId Ids.string start row total) ]


suite : Test
suite =
    describe "Klar.DataGrid.computed"
        [ test "shows the row's own value with nothing typed" <|
            \_ ->
                totalCell "l1" start |> Query.has [ S.text "20" ]
        , test "follows a valid typed value before it is saved" <|
            \_ ->
                Grid.setCells attributes [ { id = "l1", column = quantity, text = "3" } ] start
                    |> totalCell "l1"
                    |> Query.has [ S.text "30" ]
        , test "a text the rules refuse counts with the row's own value" <|
            \_ ->
                Grid.setCells attributes [ { id = "l1", column = quantity, text = "500" } ] start
                    |> totalCell "l1"
                    |> Query.has [ S.text "20" ]
        , test "other rows are not touched" <|
            \_ ->
                Grid.setCells attributes [ { id = "l1", column = quantity, text = "3" } ] start
                    |> totalCell "l2"
                    |> Query.has [ S.text "5" ]
        , test "it is read-only" <|
            \_ ->
                totalCell "l1" start |> Query.has [ S.attribute (Html.Attributes.attribute "aria-readonly" "true") ]
        , test "it is never in changes, and setCells skips it" <|
            \_ ->
                Grid.setCells attributes [ { id = "l1", column = total, text = "99" } ] start
                    |> Grid.changes attributes
                    |> Expect.equal []
        ]
