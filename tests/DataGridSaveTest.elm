module DataGridSaveTest exposing (suite)

{-| `Klar.DataGrid`: the save of each row (`saves`, `onRetrySave`) and the read-only
marker of a column.
-}

import Dict exposing (Dict)
import Expect
import Html.Attributes as Attr
import Json.Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Product =
    { sku : String, name : String }


type Msg
    = GridMsg Grid.Msg
    | RetrySave String


products : List Product
products =
    [ { sku = "p1", name = "Hammer" }, { sku = "p2", name = "Saw" }, { sku = "p3", name = "Drill" } ]


attributes : List ( String, Remote () ) -> List (Grid.Attribute String Product Msg)
attributes rowSaves =
    let
        table =
            Dict.fromList rowSaves
    in
    [ Grid.ariaLabel "Price list"
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded products)
    , Grid.columns
        [ Grid.text (Grid.columnId "sku") { header = "SKU", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly
        , Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } }
        ]
    , Grid.saves (\sku -> Dict.get sku table |> Maybe.withDefault Remote.NotAsked)
    , Grid.onRetrySave RetrySave
    ]


start : Grid.State String
start =
    Grid.init "prices"


html : List (Grid.Attribute String Product Msg) -> Grid.State String -> Query.Single Msg
html attrs state =
    Grid.view GridMsg attrs state |> Query.fromHtml


cell : String -> String -> String
cell row column =
    Grid.cellId Ids.string start row (Grid.columnId column)


saveLine : String
saveLine =
    -- the id of the line under the grid that says why p1 was not saved
    "prices_-_save_-_p1"


failure : Remote.Problem
failure =
    Remote.problem Remote.server |> Remote.withTitle "Could not store the price" |> Remote.withDetail "Price is locked"


statusSays : String -> List ( String, Remote () ) -> Expect.Expectation
statusSays words rowSaves =
    html (attributes rowSaves) start |> Query.find [ S.class "klar-data-grid__save-status" ] |> Query.has [ S.text words ]


firstCell : List ( String, Remote () ) -> Query.Single Msg
firstCell rowSaves =
    -- p2's first cell: p1 holds the Tab stop, whose clipboard box speaks for it
    html (attributes rowSaves) start |> Query.find [ S.id (cell "p2" "sku") ]


suite : Test
suite =
    describe "Klar.DataGrid saves"
        [ describe "no save"
            [ test "no row is marked and the status line is empty" <|
                \_ ->
                    Expect.all
                        [ Query.findAll [ S.class "klar-data-grid__save-mark" ] >> Query.count (Expect.equal 0)
                        , Query.find [ S.class "klar-data-grid__save-status" ] >> Query.has [ S.text "" ]
                        , Query.findAll [ S.class "klar-data-grid__save-problems" ] >> Query.count (Expect.equal 0)
                        ]
                        (html (attributes []) start)
            , test "the status line is a polite status, drawn while nothing is saved" <|
                \_ ->
                    html (attributes []) start
                        |> Query.find [ S.class "klar-data-grid__save-status" ]
                        |> Query.has [ S.attribute (Attr.attribute "role" "status") ]
            , test "a grid without saves draws the line too, empty" <|
                \_ ->
                    Grid.view GridMsg (List.take 4 (attributes [])) start
                        |> Query.fromHtml
                        |> Query.findAll [ S.class "klar-data-grid__save-mark" ]
                        |> Query.count (Expect.equal 0)
            ]
        , describe "saving"
            [ test "Loading marks the first cell with a clock and a hidden word" <|
                \_ ->
                    firstCell [ ( "p2", Remote.Loading ) ]
                        |> Expect.all
                            [ Query.has [ S.class "klar-data-grid__save-mark--saving" ]
                            , Query.find [ S.class "klar-sr-only", S.containing [ S.text "(saving)" ] ] >> Query.has [ S.text "(saving)" ]
                            ]
            , test "only the first cell carries the mark" <|
                \_ ->
                    html (attributes [ ( "p2", Remote.Loading ) ]) start
                        |> Query.find [ S.id (cell "p2" "name") ]
                        |> Query.findAll [ S.class "klar-data-grid__save-mark" ]
                        |> Query.count (Expect.equal 0)
            , test "the status line counts the rows" <|
                \_ -> statusSays "Saving 2 rows." [ ( "p1", Remote.Loading ), ( "p2", Remote.refresh (Remote.Loaded ()) ) ]
            , test "Norwegian" <|
                \_ ->
                    Grid.view GridMsg (Grid.settings (Settings.withLocale Locale.nb Settings.default) :: attributes [ ( "p2", Remote.Loading ) ]) start
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ S.class "klar-data-grid__save-status" ] >> Query.has [ S.text "Lagrer 1 rad." ]
                            , Query.find [ S.id (cell "p2" "sku") ] >> Query.has [ S.text "(lagrer)" ]
                            ]
            ]
        , describe "saved"
            [ test "Loaded () is a check mark and (saved)" <|
                \_ ->
                    firstCell [ ( "p2", Remote.Loaded () ) ]
                        |> Expect.all
                            [ Query.has [ S.class "klar-data-grid__save-mark--saved" ]
                            , Query.has [ S.text "(saved)" ]
                            ]
            , test "a settled refresh is saved" <|
                \_ -> statusSays "Saved 1 row." [ ( "p1", Remote.settle (Remote.refresh (Remote.Loaded ())) (Ok ()) ) ]
            , test "the states add up in one line" <|
                \_ -> statusSays "Saving 1 row. 1 row not saved." [ ( "p1", Remote.Loading ), ( "p2", Remote.Failed failure ), ( "p3", Remote.Loaded () ) ]
            ]
        , describe "not saved"
            [ test "the first cell is marked and described by the line that says why" <|
                \_ ->
                    firstCell [ ( "p2", Remote.Failed failure ) ]
                        |> Expect.all
                            [ Query.has [ S.class "klar-data-grid__save-mark--not-saved" ]
                            , Query.has [ S.text "(not saved)" ]
                            , Query.has [ S.attribute (Attr.attribute "aria-describedby" "prices_-_save_-_p2") ]
                            ]
            , test "the line names the row, the title and the server's message" <|
                \_ ->
                    html (attributes [ ( "p1", Remote.Failed failure ) ]) start
                        |> Query.find [ S.id saveLine ]
                        |> Query.has [ S.text "p1: not saved. Could not store the price. Price is locked" ]
            , test "the status line counts it" <|
                \_ -> statusSays "1 row not saved." [ ( "p1", Remote.Failed failure ) ]
            , test "Try again sends onRetrySave with the row id" <|
                \_ ->
                    html (attributes [ ( "p1", Remote.Failed failure ) ]) start
                        |> Query.find [ S.class "klar-data-grid__save-problem" ]
                        |> Query.find [ S.tag "button" ]
                        |> Event.simulate Event.click
                        |> Event.expect (RetrySave "p1")
            , test "the button is described by the row's line" <|
                \_ ->
                    html (attributes [ ( "p1", Remote.Failed failure ) ]) start
                        |> Query.find [ S.class "klar-data-grid__save-problem" ]
                        |> Query.find [ S.tag "button" ]
                        |> Expect.all
                            [ Query.has [ S.text "Try again" ]
                            , Query.has [ S.attribute (Attr.attribute "aria-describedby" saveLine) ]
                            ]
            , test "a problem that would fail the same way has no Try again" <|
                \_ ->
                    html (attributes [ ( "p1", Remote.Failed (Remote.problem Remote.conflict) ) ]) start
                        |> Query.find [ S.class "klar-data-grid__save-problem" ]
                        |> Query.findAll [ S.tag "button" ]
                        |> Query.count (Expect.equal 0)
            , test "without onRetrySave there is no button" <|
                \_ ->
                    Grid.view GridMsg (List.take 5 (attributes [ ( "p1", Remote.Failed failure ) ])) start
                        |> Query.fromHtml
                        |> Query.find [ S.class "klar-data-grid__save-problem" ]
                        |> Query.findAll [ S.tag "button" ]
                        |> Query.count (Expect.equal 0)
            , test "a failure after an earlier save (Kept) is not saved" <|
                \_ -> statusSays "1 row not saved." [ ( "p1", Remote.settle (Remote.refresh (Remote.Loaded ())) (Err failure) ) ]
            , test "sent again: the line stays with its button busy, and the row counts as saving" <|
                \_ ->
                    html (attributes [ ( "p1", Remote.refresh (Remote.Failed failure) ) ]) start
                        |> Expect.all
                            [ Query.find [ S.class "klar-data-grid__save-problem" ] >> Query.find [ S.tag "button" ] >> Query.has [ S.attribute (Attr.attribute "aria-busy" "true") ]
                            , Query.find [ S.class "klar-data-grid__save-status" ] >> Query.has [ S.text "Saving 1 row." ]
                            ]
            , test "in the focused cell the clipboard box carries the description" <|
                \_ ->
                    html (attributes [ ( "p1", Remote.Failed failure ) ]) start
                        |> Query.find [ S.class "klar-data-grid__clipboard" ]
                        |> Query.has [ S.attribute (Attr.attribute "aria-describedby" (cell "p1" "sku" ++ "_-_save " ++ saveLine)) ]
            , test "an invalid first cell is described by its problem and the save" <|
                \_ ->
                    let
                        attrs =
                            [ Grid.ariaLabel "Price list"
                            , Grid.rowId Ids.string .sku
                            , Grid.remote (Remote.Loaded products)
                            , Grid.columns [ Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } } |> Grid.required ]
                            , Grid.saves
                                (\sku ->
                                    if sku == "p2" then
                                        Remote.Failed failure

                                    else
                                        Remote.NotAsked
                                )
                            ]

                        nameCell =
                            Grid.cellId Ids.string start "p2" (Grid.columnId "name")

                        box =
                            Grid.inputId Ids.string start "p2" (Grid.columnId "name")

                        edited =
                            Grid.view GridMsg attrs start
                                |> Query.fromHtml
                                |> Query.find [ S.id nameCell ]
                                |> Event.simulate (Event.custom "keydown" (keyJson "Backspace"))
                                |> Event.toResult
                                |> Result.andThen (unwrap start)
                                |> Result.andThen
                                    (\state ->
                                        Grid.view GridMsg attrs state
                                            |> Query.fromHtml
                                            |> Query.find [ S.id box ]
                                            |> Event.simulate (Event.custom "keydown" (keyJson "Enter"))
                                            |> Event.toResult
                                            |> Result.andThen (unwrap state)
                                    )
                    in
                    -- p2 emptied (required: invalid) and Enter moved the focus to p3
                    case edited of
                        Ok state ->
                            Grid.view GridMsg attrs state
                                |> Query.fromHtml
                                |> Query.find [ S.id nameCell ]
                                |> Query.has [ S.attribute (Attr.attribute "aria-describedby" (nameCell ++ "_-_problem prices_-_save_-_p2")) ]

                        Err problem ->
                            Expect.fail problem
            ]
        , describe "read-only columns"
            [ test "the header of a read-only column has a lock on the line of its last word, and no hidden word (the cells' aria-readonly says it)" <|
                \_ ->
                    Grid.view GridMsg
                        [ Grid.rowId Ids.string .sku
                        , Grid.remote (Remote.Loaded products)
                        , Grid.columns [ Grid.text (Grid.columnId "sku") { header = "Stock keeping unit", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly ]
                        ]
                        start
                        |> Query.fromHtml
                        |> Query.find [ S.attribute (Attr.attribute "role" "columnheader") ]
                        |> Expect.all
                            [ Query.has [ S.text "Stock keeping " ]
                            , Query.find [ S.class "klar-data-grid__header-end" ] >> Query.has [ S.text "unit" ]
                            , Query.find [ S.class "klar-data-grid__header-end" ] >> Query.findAll [ S.class "klar-data-grid__read-only-mark" ] >> Query.count (Expect.equal 1)
                            , Query.hasNot [ S.text "read-only" ]
                            ]
            , test "an editable column's header has none" <|
                \_ ->
                    html (attributes []) start
                        |> Query.findAll [ S.class "klar-data-grid__read-only-mark" ]
                        |> Query.count (Expect.equal 1)
            , test "read-only cells are marked, editable ones are not" <|
                \_ ->
                    html (attributes []) start
                        |> Expect.all
                            [ Query.find [ S.id (cell "p2" "sku") ] >> Query.has [ S.class "klar-data-grid__cell--read-only" ]
                            , Query.find [ S.id (cell "p2" "name") ] >> Query.hasNot [ S.class "klar-data-grid__cell--read-only" ]
                            ]
            ]
        , describe "review fixes"
            [ test "Try again's click on the line moves the focus to the row's first cell" <|
                \_ ->
                    html (attributes [ ( "p2", Remote.Failed failure ) ]) start
                        |> Query.find [ S.class "klar-data-grid__save-problem" ]
                        |> Event.simulate (clickOn "prices_-_save_-_p2_-_retry")
                        |> Event.toResult
                        |> Result.andThen (unwrap start)
                        |> Result.map (Grid.focusedCell Ids.string)
                        |> Expect.equal (Ok (Just { row = "p2", column = Grid.columnId "sku" }))
            , test "a click on the line's label inside the button counts too" <|
                \_ ->
                    html (attributes [ ( "p2", Remote.Failed failure ) ]) start
                        |> Query.find [ S.class "klar-data-grid__save-problem" ]
                        |> Event.simulate
                            (Event.custom "click"
                                (Json.Encode.object [ ( "target", Json.Encode.object [ ( "id", Json.Encode.string "" ), ( "parentElement", Json.Encode.object [ ( "id", Json.Encode.string "prices_-_save_-_p2_-_retry" ) ] ) ] ) ])
                            )
                        |> Event.toResult
                        |> Result.andThen (unwrap start)
                        |> Result.map (Grid.focusedCell Ids.string)
                        |> Expect.equal (Ok (Just { row = "p2", column = Grid.columnId "sku" }))
            , test "a click on the line's text does not move the focus" <|
                \_ ->
                    html (attributes [ ( "p2", Remote.Failed failure ) ]) start
                        |> Query.find [ S.class "klar-data-grid__save-problem" ]
                        |> Event.simulate (clickOn "prices_-_save_-_p2")
                        |> Event.toResult
                        |> Expect.err
            , test "a busy Try again does not move the focus" <|
                \_ ->
                    html (attributes [ ( "p2", Remote.refresh (Remote.Failed failure) ) ]) start
                        |> Query.find [ S.class "klar-data-grid__save-problem" ]
                        |> Event.simulate (clickOn "prices_-_save_-_p2_-_retry")
                        |> Event.toResult
                        |> Expect.err
            , test "the Try again buttons are named by their row, in both languages" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            html (attributes [ ( "p2", Remote.Failed failure ) ]) start
                                |> Query.find [ S.tag "button" ]
                                |> Query.has [ S.attribute (Attr.attribute "aria-label" "Try again: p2") ]
                        , \_ ->
                            Grid.view GridMsg (Grid.settings (Settings.withLocale Locale.nb Settings.default) :: attributes [ ( "p2", Remote.Failed failure ) ]) start
                                |> Query.fromHtml
                                |> Query.find [ S.tag "button" ]
                                |> Query.has [ S.attribute (Attr.attribute "aria-label" "Prøv igjen: p2"), S.text "Prøv igjen" ]
                        ]
                        ()
            , test "a saved row edited again shows no saved mark" <|
                \_ ->
                    let
                        attrs =
                            attributes [ ( "p2", Remote.Loaded () ) ]

                        box =
                            Grid.inputId Ids.string start "p2" (Grid.columnId "name")

                        edited =
                            Grid.view GridMsg attrs start
                                |> Query.fromHtml
                                |> Query.find [ S.id (cell "p2" "name") ]
                                |> Event.simulate (Event.custom "keydown" (keyJson "x"))
                                |> Event.toResult
                                |> Result.andThen (unwrap start)
                                |> Result.andThen
                                    (\state ->
                                        Grid.view GridMsg attrs state
                                            |> Query.fromHtml
                                            |> Query.find [ S.id box ]
                                            |> Event.simulate (Event.custom "keydown" (keyJson "Enter"))
                                            |> Event.toResult
                                            |> Result.andThen (unwrap state)
                                    )
                    in
                    case edited of
                        Ok state ->
                            Grid.view GridMsg attrs state
                                |> Query.fromHtml
                                |> Expect.all
                                    [ Query.findAll [ S.class "klar-data-grid__save-mark" ] >> Query.count (Expect.equal 0)
                                    , Query.find [ S.class "klar-data-grid__save-status" ] >> Query.hasNot [ S.text "Saved" ]
                                    ]

                        Err problem ->
                            Expect.fail problem
            , test "while rows are saving the saved ones are not counted, so answers do not change the line" <|
                \_ ->
                    Expect.all
                        [ \_ -> statusSays "Saving 2 rows." [ ( "p1", Remote.Loading ), ( "p2", Remote.Loading ) ]
                        , \_ ->
                            html (attributes [ ( "p1", Remote.Loading ), ( "p2", Remote.Loaded () ), ( "p3", Remote.Loaded () ) ]) start
                                |> Query.find [ S.class "klar-data-grid__save-status" ]
                                |> Query.has [ S.text "Saving 1 row." ]
                        , \_ ->
                            html (attributes [ ( "p1", Remote.Loading ), ( "p2", Remote.Loaded () ) ]) start
                                |> Query.find [ S.class "klar-data-grid__save-status" ]
                                |> Query.hasNot [ S.text "Saved" ]
                        , \_ -> statusSays "Saved 3 rows." [ ( "p1", Remote.Loaded () ), ( "p2", Remote.Loaded () ), ( "p3", Remote.Loaded () ) ]
                        ]
                        ()
            ]
        ]


clickOn : String -> ( String, Json.Encode.Value )
clickOn id =
    Event.custom "click" (Json.Encode.object [ ( "target", Json.Encode.object [ ( "id", Json.Encode.string id ) ] ) ])


keyJson : String -> Json.Encode.Value
keyJson name =
    Json.Encode.object
        [ ( "key", Json.Encode.string name )
        , ( "ctrlKey", Json.Encode.bool False )
        , ( "metaKey", Json.Encode.bool False )
        , ( "shiftKey", Json.Encode.bool False )
        , ( "altKey", Json.Encode.bool False )
        ]


unwrap : Grid.State String -> Msg -> Result String (Grid.State String)
unwrap state msg =
    case msg of
        GridMsg inner ->
            Ok (Tuple.first (Grid.update inner state))

        RetrySave _ ->
            Err "a retry, not a grid message"
