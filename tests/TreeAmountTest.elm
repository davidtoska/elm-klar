module TreeAmountTest exposing (suite)

{-| `Tree.withAmount`: the trailing amount of a row, drawn last in the row (so part
of the node's accessible name after the label), also in a `virtual` tree, a
`compact` tree and while the filter is active.
-}

import Expect
import Html
import Html.Attributes as Attr
import Klar.Ids as Ids
import Klar.Tree as Tree
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = TreeMsg Tree.Msg


suite : Test
suite =
    describe "Klar.Tree.withAmount"
        [ test "draws the value in a tabular span inside the row" <|
            \_ ->
                render [] start nodes
                    |> Query.find [ Selector.id "t-l-bank" ]
                    |> Query.find [ Selector.class "klar-tree__amount" ]
                    |> Expect.all
                        [ Query.has [ Selector.text "12 450,00" ]
                        , Query.has [ Selector.class "klar-tabular" ]
                        ]
        , test "the value is the last child of the row, after the label" <|
            \_ ->
                render [] start nodes
                    |> Query.find [ Selector.id "t-l-bank" ]
                    |> Query.children []
                    |> Query.index -1
                    |> Query.has [ Selector.class "klar-tree__amount" ]
        , test "a hidden comma separates the label from the amount in the name" <|
            \_ ->
                render [] start nodes
                    |> Query.find [ Selector.id "t-l-bank" ]
                    |> Query.children []
                    |> Expect.all
                        [ Query.index -2 >> Query.has [ Selector.class "klar-sr-only", Selector.text ", " ]
                        , Query.index -1 >> Query.has [ Selector.class "klar-tree__amount" ]
                        ]
        , test "a node without an amount has no value element" <|
            \_ ->
                render [] start nodes
                    |> Query.find [ Selector.id "t-l-cash" ]
                    |> Query.hasNot [ Selector.class "klar-tree__amount" ]
        , test "the treeitem is named by the row, which holds the value" <|
            \_ ->
                render [] start nodes
                    |> Query.find [ Selector.id "t-n-bank" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-labelledby" "t-l-bank") ]
        , test "works with virtual rows" <|
            \_ ->
                render [ Tree.virtual { rowHeight = 28, height = 280 } ] start nodes
                    |> Query.findAll [ Selector.class "klar-tree__amount" ]
                    |> Query.count (Expect.equal 1)
        , test "works compact" <|
            \_ ->
                render [ Tree.compact ] start nodes
                    |> Query.has [ Selector.class "klar-tree__amount" ]
        , test "stays on the rows that match the filter" <|
            \_ ->
                render [ Tree.filterBox ] (Tree.setQuery "bank" start) nodes
                    |> Query.find [ Selector.class "klar-tree__amount" ]
                    |> Query.has [ Selector.text "12 450,00" ]
        ]


start : Tree.State String
start =
    Tree.init "t"


nodes : List (Tree.Node String)
nodes =
    [ Tree.leaf Ids.string "bank" "Bank account" |> Tree.withAmount "12 450,00"
    , Tree.leaf Ids.string "cash" "Cash"
    ]


render : List (Tree.Attribute String Msg) -> Tree.State String -> List (Tree.Node String) -> Query.Single Msg
render attributes state ns =
    Html.div [] [ Tree.view TreeMsg (Tree.ariaLabel "Accounts" :: attributes) state ns ]
        |> Query.fromHtml
