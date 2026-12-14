module DataGridPinnedTest exposing (suite)

{-| `Klar.DataGrid.pinned`: the first column stays in view while the grid scrolls
sideways (its header, cells and footer cell are sticky, on a ground of their own,
with a line at the edge), and only the first column can be pinned.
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


type alias Student =
    { id : String, name : String, minutes : Maybe Float }


students : List Student
students =
    [ { id = "s1", name = "Ada", minutes = Just 5 }, { id = "s2", name = "Bo", minutes = Nothing } ]


name : Grid.ColumnId
name =
    Grid.columnId "name"


minutes : Grid.ColumnId
minutes =
    Grid.columnId "minutes"


nameColumn : Grid.Column Student
nameColumn =
    Grid.text name { header = "Student", get = .name, set = \v s -> { s | name = v } } |> Grid.readOnly


minutesColumn : Grid.Column Student
minutesColumn =
    Grid.number minutes { header = "Minutes late", get = .minutes, set = \v s -> { s | minutes = v } } |> Grid.footerSum


html : List (Grid.Column Student) -> Query.Single Grid.Msg
html columns =
    Grid.view identity
        [ Grid.ariaLabel "Register"
        , Grid.rowId Ids.string .id
        , Grid.remote (Remote.Loaded students)
        , Grid.columns columns
        ]
        (Grid.init "register")
        |> Query.fromHtml


pinnedCount : List (Grid.Column Student) -> Int -> Expect.Expectation
pinnedCount columns count =
    html columns
        |> Query.findAll [ S.class "klar-data-grid__cell--pinned" ]
        |> Query.count (Expect.equal count)


cellOf : String -> Grid.ColumnId -> String
cellOf row column =
    Grid.cellId Ids.string (Grid.init "register") row column


suite : Test
suite =
    describe "Klar.DataGrid.pinned"
        [ test "the first column's header, cells and footer cell are pinned (1 + 2 + 1)" <|
            \_ ->
                pinnedCount [ nameColumn |> Grid.pinned, minutesColumn ] 4
        , test "a body cell of the first column carries it, the others do not" <|
            \_ ->
                Expect.all
                    [ \q -> q |> Query.find [ S.id (cellOf "s1" name) ] |> Query.has [ S.class "klar-data-grid__cell--pinned" ]
                    , \q -> q |> Query.find [ S.id (cellOf "s1" minutes) ] |> Query.hasNot [ S.class "klar-data-grid__cell--pinned" ]
                    ]
                    (html [ nameColumn |> Grid.pinned, minutesColumn ])
        , test "the header of the first column is pinned" <|
            \_ ->
                html [ nameColumn |> Grid.pinned, minutesColumn ]
                    |> Query.findAll [ S.attribute (Html.Attributes.attribute "role" "columnheader"), S.class "klar-data-grid__cell--pinned" ]
                    |> Query.count (Expect.equal 1)
        , test "the table and the root say the grid has a pinned column" <|
            \_ ->
                Expect.all
                    [ \q -> q |> Query.has [ S.class "klar-data-grid--pinned" ]
                    , \q -> q |> Query.find [ S.attribute (Html.Attributes.attribute "role" "grid") ] |> Query.has [ S.class "klar-data-grid__table--pinned" ]
                    ]
                    (html [ nameColumn |> Grid.pinned, minutesColumn ])
        , test "a later column given pinned scrolls with the rest" <|
            \_ ->
                pinnedCount [ nameColumn, minutesColumn |> Grid.pinned ] 0
        , test "no pinned column, no pinned cells and no pinned table" <|
            \_ ->
                html [ nameColumn, minutesColumn ]
                    |> Query.findAll [ S.class "klar-data-grid__table--pinned" ]
                    |> Query.count (Expect.equal 0)
        , test "the pinned cells are sticky at the start, over the others, with a line at the edge" <|
            \_ ->
                Css.rules
                    |> String.contains ".klar-data-grid__table--pinned .klar-data-grid__cell--pinned{position: sticky;inset-inline-start: 0;z-index: var(--klar-z-sticky);border-inline-end: 1px solid var(--klar-border)}"
                    |> Expect.equal True
        , test "they have an opaque ground, before the tints so a changed or selected cell keeps its own" <|
            \_ ->
                let
                    ground =
                        String.indexes ".klar-data-grid__cell--pinned{background: var(--klar-surface)}" Css.rules

                    selected =
                        String.indexes ".klar-data-grid__cell--selected{" Css.rules
                in
                case ( ground, selected ) of
                    ( g :: _, s :: _ ) ->
                        Expect.lessThan s g

                    _ ->
                        Expect.fail "a rule is missing"
        , test "a focused cell is scrolled clear of the pinned column: the other cells' focus targets keep its width as scroll margin" <|
            \_ ->
                Css.rules
                    |> String.contains ".klar-data-grid__cell:not(.klar-data-grid__cell--pinned) :is(.klar-data-grid__clipboard,.klar-data-grid__input){scroll-margin-inline-start: var(--klar-data-grid-pin-w)}"
                    |> Expect.equal True
        , test "no scroll padding on the box, which would throw the sideways scroll back on a move in the pinned column" <|
            \_ ->
                Css.rules
                    |> String.contains "scroll-padding-inline-start: var(--klar-data-grid-pin-w)"
                    |> Expect.equal False
        , test "a focused pinned cell (its problem bubble) is over the pinned cells of the rows below" <|
            \_ ->
                Css.rules
                    |> String.contains ".klar-data-grid__table--pinned .klar-data-grid__cell--pinned:focus-within{z-index: calc(var(--klar-z-sticky) + 2)}"
                    |> Expect.equal True
        , test "in a narrow grid (under 480px, as Klar.Table) the column scrolls with the rest" <|
            \_ ->
                Css.rules
                    |> String.contains "@container klar-data-grid (max-width: 480px)"
                    |> Expect.equal True
        ]
