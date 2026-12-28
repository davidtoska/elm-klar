module DataGridReadOnlyTest exposing (suite)

{-| `Klar.DataGrid`: the visible cue of a read-only column (a modifier class, the
`aria-readonly` attribute and the stylesheet rules, with a non-colour cue in forced colors).
-}

import Expect
import Html.Attributes
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Remote as Remote
import Support.Css as Css
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Product =
    { sku : String, name : String }


attributes : List (Grid.Attribute String Product Grid.Msg)
attributes =
    [ Grid.ariaLabel "Price list"
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded [ { sku = "p1", name = "One" }, { sku = "p2", name = "Two" } ])
    , Grid.columns
        [ Grid.text (Grid.columnId "sku") { header = "SKU", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly
        , Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } }
        ]
    ]


cellOf : String -> String -> Query.Single Grid.Msg
cellOf row column =
    Grid.view identity attributes (Grid.init "ro")
        |> Query.fromHtml
        |> Query.find [ S.id (Grid.cellId Ids.string (Grid.init "ro") row (Grid.columnId column)) ]


suite : Test
suite =
    describe "Klar.DataGrid read-only cue"
        [ test "a read-only cell has the modifier class and aria-readonly" <|
            \_ ->
                cellOf "p1" "sku"
                    |> Query.has [ S.class "klar-data-grid__cell--read-only", S.attribute (Html.Attributes.attribute "aria-readonly" "true") ]
        , test "an editable cell has neither" <|
            \_ ->
                cellOf "p1" "name"
                    |> Query.hasNot [ S.class "klar-data-grid__cell--read-only" ]
        , test "the stylesheet mutes the read-only cell with a token, keeping selected and changed tints" <|
            \_ ->
                Css.rules
                    |> String.contains ".klar-data-grid__cell--read-only:not(.klar-data-grid__cell--selected):not(.klar-data-grid__cell--changed){background: var(--klar-surface-sunken)}"
                    |> Expect.equal True
        , test "forced colors get a dotted line, not a colour" <|
            \_ ->
                Css.rules
                    |> String.contains ".klar-data-grid__cell--read-only{border-inline-start: 2px dotted CanvasText}"
                    |> Expect.equal True
        ]
