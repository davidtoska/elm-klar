module TableStaticListTest exposing (suite)

{-| What the docs promise for short, fixed tables: `unpaged` shows every row with no
footer, a row with `onRowClick` can take the focus back from a drawer (it is
focusable and has an id), and several tables can share one message of the
application through one helper (the recipe "A short, fixed table").
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Remote exposing (Remote(..))
import Klar.Table as Table
import Support.Ids as Ids
import Support.Orders as Orders exposing (Order, generated, sortButton, sortClick)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type HomeTable
    = Latest
    | Overdue


type Msg
    = HomeTable HomeTable Table.Msg
    | Opened Order


type alias Model =
    { latest : Table.State String
    , overdue : Table.State String
    }


people : List (Table.Attribute String Order Msg)
people =
    [ Table.columns
        [ Table.text (Table.columnId "number") "Order" .number []
        , Table.text (Table.columnId "customer") "Customer" .customer []
        ]
    , Table.remote (Loaded (generated 60))
    , Table.rowId Ids.strings .number
    , Table.ariaLabel "Orders"
    ]


draw : HomeTable -> List (Table.Attribute String Order Msg) -> Table.State String -> Html Msg
draw which attributes state =
    Table.view (HomeTable which) (people ++ attributes) state


stepTable : (Table.Msg -> msg) -> Table.Msg -> Table.State id -> (Table.State id -> model) -> ( model, Cmd msg )
stepTable toMsg m state put =
    let
        ( next, cmd ) =
            Table.update m state
    in
    ( put next, Cmd.map toMsg cmd )


update : Msg -> Model -> Model
update msg model =
    case msg of
        HomeTable which m ->
            Tuple.first <|
                case which of
                    Latest ->
                        stepTable (HomeTable Latest) m model.latest (\t -> { model | latest = t })

                    Overdue ->
                        stepTable (HomeTable Overdue) m model.overdue (\t -> { model | overdue = t })

        Opened _ ->
            model


suite : Test
suite =
    describe "Klar.Table (short, fixed tables)"
        [ test "unpaged shows all 60 rows although a page holds 25" <|
            \_ ->
                draw Latest [ Table.unpaged ] (Table.init "home-latest")
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-table__row" ]
                    |> Query.count (Expect.equal 60)
        , test "unpaged has no pagination footer" <|
            \_ ->
                draw Latest [ Table.unpaged ] (Table.init "home-latest")
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-pagination" ]
                    |> Query.count (Expect.equal 0)
        , test "without unpaged the table pages 25 rows" <|
            \_ ->
                draw Latest [] (Table.init "home-latest")
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-table__row" ]
                    |> Query.count (Expect.equal 25)
        , test "only onRowClick makes a row clickable and focusable (so Drawer.open \"\" can give focus back to it)" <|
            \_ ->
                let
                    row attrs =
                        draw Latest attrs (Table.init "home-latest")
                            |> Query.fromHtml
                            |> Query.findAll [ Selector.class "klar-table__row" ]
                            |> Query.index 1
                in
                Expect.all
                    [ \_ -> row [ Table.onRowClick Opened ] |> Query.has [ Selector.class "klar-table__row--clickable", Selector.attribute (Attr.tabindex -1) ]
                    , \_ -> row [] |> Query.hasNot [ Selector.class "klar-table__row--clickable" ]
                    , \_ -> row [] |> Query.hasNot [ Selector.attribute (Attr.tabindex -1) ]
                    ]
                    ()
        , test "two tables routed through one message keep their own state" <|
            \_ ->
                let
                    model =
                        { latest = Table.init "home-latest", overdue = Table.init "home-overdue" }

                    clicked =
                        draw Overdue [] model.overdue
                            |> Query.fromHtml
                            |> Query.find (sortButton "Customer")
                            |> Event.simulate (sortClick False)
                            |> Event.toResult
                            |> Result.map (\msg -> update msg model)
                in
                case clicked of
                    Ok after ->
                        Expect.equal
                            ( Table.sort after.latest, Table.sort after.overdue )
                            ( [], [ ( Table.columnId "customer", Table.Ascending ) ] )

                    Err problem ->
                        Expect.fail problem
        ]
