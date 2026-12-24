module DataGridWidthTest exposing (suite)

{-| `Klar.DataGrid.width`: the table says every track, the other columns share the room
left, no column is narrower than its header needs, and pinned columns stick after the
widths of those before them.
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
    { id : String, line : Int, code : String, message : String }


lines : List Line
lines =
    [ { id = "1", line = 1, code = "A1", message = "Not a number" } ]


named : String -> Grid.Column Line
named header =
    Grid.text (Grid.columnId "code") { header = header, get = .code, set = \v row -> { row | code = v } }


line : Grid.Column Line
line =
    Grid.computed (Grid.columnId "line") { header = "No", get = \row -> String.fromInt row.line }


message : Grid.Column Line
message =
    Grid.text (Grid.columnId "message") { header = "Message", get = .message, set = \v row -> { row | message = v } }


grid : List (Grid.Attribute String Line Grid.Msg) -> List (Grid.Column Line) -> Query.Single Grid.Msg
grid more columns =
    Grid.view identity
        ([ Grid.ariaLabel "Lines", Grid.rowId Ids.string .id, Grid.remote (Remote.Loaded lines), Grid.columns columns ] ++ more)
        (Grid.init "lines")
        |> Query.fromHtml


style : String -> S.Selector
style value =
    S.attribute (Html.Attributes.attribute "style" value)


tracks : String -> Query.Single Grid.Msg -> Expect.Expectation
tracks expected html =
    html
        |> Query.find [ S.attribute (Html.Attributes.attribute "role" "grid") ]
        |> Query.has [ style ("--klar-data-grid-columns:" ++ expected) ]


suite : Test
suite =
    describe "Klar.DataGrid.width"
        [ test "a column with a width takes it, the others share the room left" <|
            \_ -> grid [] [ line |> Grid.width 64, named "Code", message ] |> tracks "64px minmax(8rem,1fr) minmax(8rem,1fr)"
        , test "a grid without widths says no tracks" <|
            \_ -> grid [] [ line, message ] |> Query.findAll [ S.class "klar-data-grid__table", S.attribute (Html.Attributes.attribute "style" "") ] |> Query.count (Expect.equal 0)
        , test "it is never narrower than its header's longest word needs" <|
            \_ -> grid [] [ named "Warehouse no" |> Grid.width 30, message ] |> tracks "93px minmax(8rem,1fr)"
        , test "in a virtual grid the whole header fits, on one line" <|
            \_ -> grid [ Grid.virtual ] [ named "Warehouse no" |> Grid.width 30, message ] |> tracks "116px minmax(8rem,1fr)"
        , test "a column without a header text may be as narrow as 24 pixels, never less" <|
            \_ -> grid [] [ named "" |> Grid.width 3, message ] |> tracks "24px minmax(8rem,1fr)"
        , test "when every column has a width the last one takes the room left over" <|
            \_ -> grid [] [ line |> Grid.width 80, message |> Grid.width 200 ] |> tracks "80px minmax(200px,1fr)"
        , test "the last wins, and the order of the modifiers does not matter" <|
            \_ -> grid [] [ line |> Grid.width 80 |> Grid.pinned |> Grid.width 100, message ] |> tracks "100px minmax(8rem,1fr);--klar-data-grid-pins-w:100px"
        , test "pinned columns stick after the widths of those before them" <|
            \_ ->
                Expect.all
                    [ tracks "80px 12rem 90px minmax(8rem,1fr);--klar-data-grid-pins-w:calc(80px + 12rem + 90px)"
                    , Query.find [ S.id (Grid.cellId Ids.string (Grid.init "lines") "1" (Grid.columnId "code")) ] >> Query.has [ style "--klar-data-grid-pin-at:80px" ]
                    , Query.find [ S.id (Grid.cellId Ids.string (Grid.init "lines") "1" (Grid.columnId "third")) ] >> Query.has [ style "--klar-data-grid-pin-at:calc(80px + 12rem)" ]
                    ]
                    (grid []
                        [ line |> Grid.width 80 |> Grid.pinned
                        , named "Code" |> Grid.pinned
                        , Grid.computed (Grid.columnId "third") { header = "Third", get = .code } |> Grid.width 90 |> Grid.pinned
                        , message
                        ]
                    )
        , test "the column of Remove buttons keeps its own width at the end" <|
            \_ ->
                Grid.view Just
                    [ Grid.rowId Ids.string .id
                    , Grid.remote (Remote.Loaded lines)
                    , Grid.columns [ line |> Grid.width 80, message |> Grid.width 200 ]
                    , Grid.onRemove (\_ -> Nothing)
                    ]
                    (Grid.init "lines")
                    |> Query.fromHtml
                    |> Query.find [ S.attribute (Html.Attributes.attribute "role" "grid") ]
                    |> Query.has [ style "--klar-data-grid-columns:80px minmax(200px,1fr) var(--klar-data-grid-remove-w)" ]
        ]
