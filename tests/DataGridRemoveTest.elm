module DataGridRemoveTest exposing (suite)

{-| `Klar.DataGrid.onRemove`: a last column with a Remove button per row, in the arrow
path, named for its row in both languages; Enter and a click send the message, Delete
does not, and a copy leaves the column out.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Support.Css as Css
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Product =
    { sku : String, name : String }


type Msg
    = GridMsg Grid.Msg
    | Remove String


name : Grid.ColumnId
name =
    Grid.columnId "name"


sku : Grid.ColumnId
sku =
    Grid.columnId "sku"


{-| The id of the grid's own column of Remove buttons, to find its cells by `cellId`.
-}
removeColumn : Grid.ColumnId
removeColumn =
    Grid.columnId "klar:remove"


attributesIn : Locale -> List (Grid.Attribute String Product Msg)
attributesIn locale =
    [ Grid.ariaLabel "Products"
    , Grid.settings (Settings.withLocale locale Settings.default)
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded [ { sku = "p1", name = "Hammer" }, { sku = "p2", name = "Saw" } ])
    , Grid.onRemove Remove
    , Grid.columns
        [ Grid.text name { header = "Product", get = .name, set = \v p -> { p | name = v } }
        , Grid.text sku { header = "SKU", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly
        ]
    ]


attributes : List (Grid.Attribute String Product Msg)
attributes =
    attributesIn Locale.en


start : Grid.State String
start =
    Grid.init "products"


key : { ctrl : Bool } -> String -> ( String, Encode.Value )
key mods name_ =
    keyWith { ctrl = mods.ctrl, shift = False, repeat = False } name_


keyWith : { ctrl : Bool, shift : Bool, repeat : Bool } -> String -> ( String, Encode.Value )
keyWith mods name_ =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name_ )
            , ( "ctrlKey", Encode.bool mods.ctrl )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool mods.shift )
            , ( "altKey", Encode.bool False )
            , ( "repeat", Encode.bool mods.repeat )
            ]
        )


{-| The grid's status line has this text.
-}
says : String -> Grid.State String -> Expect.Expectation
says words state =
    Grid.view GridMsg attributes state |> Query.fromHtml |> Query.has [ S.containing [ S.text words ] ]


cellOf : List (Grid.Attribute String Product Msg) -> Grid.State String -> String -> Grid.ColumnId -> Query.Single Msg
cellOf attrs state row column =
    Grid.view GridMsg attrs state
        |> Query.fromHtml
        |> Query.find [ S.id (Grid.cellId Ids.string state row column) ]


{-| The message an event on a cell sends.
-}
sent : Grid.State String -> String -> Grid.ColumnId -> ( String, Encode.Value ) -> Result String Msg
sent state row column event =
    cellOf attributes state row column
        |> Event.simulate event
        |> Event.toResult


{-| Apply a grid message (an event on a cell) to the state.
-}
step : String -> Grid.ColumnId -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
step row column event state =
    case sent state row column event of
        Ok (GridMsg inner) ->
            Ok (Tuple.first (Grid.update inner state))

        Ok (Remove id) ->
            Err ("removed " ++ id)

        Err problem ->
            Err problem


{-| Apply the grid message an event on the element found by these selectors sends.
-}
onElement : List S.Selector -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
onElement selector event state =
    case Grid.view GridMsg attributes state |> Query.fromHtml |> Query.find selector |> Event.simulate event |> Event.toResult of
        Ok (GridMsg inner) ->
            Ok (Tuple.first (Grid.update inner state))

        Ok (Remove id) ->
            Err ("removed " ++ id)

        Err problem ->
            Err problem


suite : Test
suite =
    describe "Klar.DataGrid.onRemove"
        [ test "each row ends with a gridcell holding a Remove button named for its row" <|
            \_ ->
                cellOf attributes start "p2" removeColumn
                    |> Query.has [ S.attribute (Attr.attribute "role" "gridcell"), S.attribute (Attr.attribute "aria-colindex" "3") ]
        , test "the button is named \"Remove row: \" and the row's first column" <|
            \_ ->
                cellOf attributes start "p2" removeColumn
                    |> Query.find [ S.tag "button" ]
                    |> Query.has [ S.attribute (Attr.attribute "aria-label" "Remove row: Saw"), S.attribute (Attr.type_ "button") ]
        , test "in Norwegian it is \"Fjern rad: \"" <|
            \_ ->
                cellOf (attributesIn Locale.nb) start "p1" removeColumn
                    |> Query.find [ S.tag "button" ]
                    |> Query.has [ S.attribute (Attr.attribute "aria-label" "Fjern rad: Hammer") ]
        , test "the column counts in aria-colcount and its header is said, not shown" <|
            \_ ->
                Grid.view GridMsg attributes start
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.attribute (Attr.attribute "role" "grid") ] >> Query.has [ S.attribute (Attr.attribute "aria-colcount" "3") ]
                        , Query.findAll [ S.attribute (Attr.attribute "role" "columnheader") ]
                            >> Query.index 2
                            >> Query.find [ S.class "klar-sr-only" ]
                            >> Query.has [ S.text "Remove row" ]
                        ]
        , test "a click on the button sends the message with the row's id" <|
            \_ ->
                cellOf attributes start "p2" removeColumn
                    |> Query.find [ S.tag "button" ]
                    |> Event.simulate (Event.custom "click" (Encode.object [ ( "shiftKey", Encode.bool False ) ]))
                    |> Event.expect (Remove "p2")
        , test "ArrowRight from the last column of data reaches the Remove cell, whose button is then the Tab stop" <|
            \_ ->
                start
                    |> step "p1" name (key { ctrl = False } "End")
                    |> Result.map
                        (\state ->
                            Expect.all
                                [ \s -> Grid.focusedCell Ids.string s |> Maybe.map (.column >> Grid.columnName) |> Expect.equal (Just "klar:remove")
                                , \s -> cellOf attributes s "p1" removeColumn |> Query.find [ S.tag "button" ] |> Query.has [ S.attribute (Attr.tabindex 0) ]
                                , \s -> cellOf attributes s "p2" removeColumn |> Query.find [ S.tag "button" ] |> Query.has [ S.attribute (Attr.tabindex -1) ]
                                ]
                                state
                        )
                    |> Result.withDefault (Expect.fail "End did not move")
        , test "Enter on the Remove cell sends the message" <|
            \_ ->
                start
                    |> step "p1" name (key { ctrl = False } "End")
                    |> Result.map (\state -> sent state "p1" removeColumn (key { ctrl = False } "Enter") |> Expect.equal (Ok (Remove "p1")))
                    |> Result.withDefault (Expect.fail "End did not move")
        , test "Delete on the Remove cell removes nothing (Delete empties cells)" <|
            \_ ->
                start
                    |> step "p1" name (key { ctrl = False } "End")
                    |> Result.map (\state -> sent state "p1" removeColumn (key { ctrl = False } "Delete") |> Expect.notEqual (Ok (Remove "p1")))
                    |> Result.withDefault (Expect.fail "End did not move")
        , test "a key that would edit the Remove cell says Enter removes the row" <|
            \_ ->
                start
                    |> step "p1" name (key { ctrl = False } "End")
                    |> Result.andThen (step "p1" removeColumn (key { ctrl = False } "x"))
                    |> Result.map (\state -> Grid.view GridMsg attributes state |> Query.fromHtml |> Query.has [ S.containing [ S.text "Enter removes the row." ] ])
                    |> Result.withDefault (Expect.fail "a key was not handled")
        , test "a copy of every cell leaves the Remove column out" <|
            \_ ->
                start
                    |> step "p1" name (key { ctrl = True } "a")
                    |> Result.andThen (step "p1" name (key { ctrl = True } "c"))
                    |> Result.map
                        (\state ->
                            cellOf attributes state "p1" name
                                |> Query.find [ S.tag "textarea" ]
                                |> Query.has [ S.attribute (Attr.value "Hammer\tp1\nSaw\tp2") ]
                        )
                    |> Result.withDefault (Expect.fail "the copy keys were not handled")
        , test "a held Enter (a repeated keydown) removes nothing" <|
            \_ ->
                start
                    |> step "p1" name (key { ctrl = False } "End")
                    |> Result.map (\state -> sent state "p1" removeColumn (keyWith { ctrl = False, shift = False, repeat = True } "Enter") |> Expect.notEqual (Ok (Remove "p1")))
                    |> Result.withDefault (Expect.fail "End did not move")
        , test "a click with Ctrl (Mod+Enter's click) removes nothing" <|
            \_ ->
                cellOf attributes start "p1" removeColumn
                    |> Query.find [ S.tag "button" ]
                    |> Event.simulate (Event.custom "click" (Encode.object [ ( "shiftKey", Encode.bool False ), ( "ctrlKey", Encode.bool True ) ]))
                    |> Event.toResult
                    |> Expect.err
        , test "the Remove gridcell is aria-readonly" <|
            \_ ->
                cellOf attributes start "p1" removeColumn
                    |> Query.has [ S.attribute (Attr.attribute "aria-readonly" "true") ]
        , test "a range that ends on the Remove cell draws the clipboard box there, and the button leaves the focus" <|
            \_ ->
                start
                    |> step "p1" name (keyWith { ctrl = False, shift = True, repeat = False } "End")
                    |> Result.map
                        (\state ->
                            Expect.all
                                [ \s -> Grid.focusedCell Ids.string s |> Maybe.map (.column >> Grid.columnName) |> Expect.equal (Just "klar:remove")
                                , \s -> cellOf attributes s "p1" removeColumn |> Query.has [ S.class "klar-data-grid__clipboard" ]
                                , \s -> cellOf attributes s "p1" removeColumn |> Query.find [ S.tag "button" ] |> Query.has [ S.attribute (Attr.tabindex -1) ]
                                ]
                                state
                        )
                    |> Result.withDefault (Expect.fail "Shift+End did not extend")
        , test "a copy from the Remove cell of a range copies the cells of data" <|
            \_ ->
                start
                    |> step "p1" name (keyWith { ctrl = False, shift = True, repeat = False } "End")
                    |> Result.andThen (step "p1" removeColumn (key { ctrl = True } "c"))
                    |> Result.map
                        (\state ->
                            cellOf attributes state "p1" removeColumn
                                |> Query.find [ S.tag "textarea" ]
                                |> Query.has [ S.attribute (Attr.value "Hammer\tp1") ]
                        )
                    |> Result.withDefault (Expect.fail "the copy keys were not handled")
        , test "a whole row selected counts its cells of data only" <|
            \_ ->
                start
                    |> step "p1" name (keyWith { ctrl = False, shift = True, repeat = False } " ")
                    |> Result.map (says "2 cells selected.")
                    |> Result.withDefault (Expect.fail "Shift+Space was not handled")
        , test "typing on the Remove cell of a range does not say Enter removes the row" <|
            \_ ->
                start
                    |> step "p1" name (keyWith { ctrl = False, shift = True, repeat = False } "End")
                    |> Result.andThen (step "p1" removeColumn (key { ctrl = False } "x"))
                    |> Result.map (\state -> Grid.view GridMsg attributes state |> Query.fromHtml |> Query.hasNot [ S.containing [ S.text "Enter removes the row." ] ])
                    |> Result.withDefault (Expect.fail "a key was not handled")
        , test "a row whose first cell is empty is named by its number" <|
            \_ ->
                Grid.view GridMsg (attributes ++ [ Grid.remote (Remote.Loaded [ { sku = "p1", name = "Hammer" }, { sku = "p2", name = "" } ]) ]) start
                    |> Query.fromHtml
                    |> Query.find [ S.id (Grid.cellId Ids.string start "p2" removeColumn) ]
                    |> Query.find [ S.tag "button" ]
                    |> Query.has [ S.attribute (Attr.attribute "aria-label" "Remove row 2") ]
        , test "the column is not in changes and leaves canSave alone" <|
            \_ ->
                Expect.all
                    [ \s -> Grid.changes attributes s |> List.length |> Expect.equal 0
                    , \s -> Grid.canSave attributes s |> Expect.equal True
                    ]
                    start
        , test "a range that ends on the Remove cell has its fill handle on its last column of data" <|
            \_ ->
                start
                    |> step "p1" name (keyWith { ctrl = False, shift = True, repeat = False } "End")
                    |> Result.map
                        (\state ->
                            Expect.all
                                [ \s -> cellOf attributes s "p1" sku |> Query.has [ S.class "klar-data-grid__fill-handle" ]
                                , \s -> cellOf attributes s "p1" removeColumn |> Query.findAll [ S.class "klar-data-grid__fill-handle" ] |> Query.count (Expect.equal 0)
                                ]
                                state
                        )
                    |> Result.withDefault (Expect.fail "Shift+End did not extend")
        , test "a range of Remove cells alone has no fill handle" <|
            \_ ->
                start
                    |> step "p1" name (key { ctrl = False } "End")
                    |> Result.andThen (step "p1" removeColumn (keyWith { ctrl = False, shift = True, repeat = False } "ArrowDown"))
                    |> Result.map
                        (\state ->
                            Grid.view GridMsg attributes state
                                |> Query.fromHtml
                                |> Query.findAll [ S.class "klar-data-grid__fill-handle" ]
                                |> Query.count (Expect.equal 0)
                        )
                    |> Result.withDefault (Expect.fail "Shift+ArrowDown did not extend")
        , test "the fill handle of such a range let go on the next row's Remove cell fills that row's cells of data" <|
            \_ ->
                start
                    |> step "p1" name (keyWith { ctrl = False, shift = True, repeat = False } "End")
                    |> Result.andThen (onElement [ S.class "klar-data-grid__fill-handle" ] (Event.custom "pointerdown" (Encode.object [ ( "pointerType", Encode.string "mouse" ), ( "button", Encode.int 0 ) ])))
                    |> Result.andThen (step "p2" removeColumn (Event.custom "pointerup" (Encode.object [])))
                    |> Result.map (\state -> cellOf attributes state "p2" name |> Query.has [ S.containing [ S.text "Hammer" ] ])
                    |> Result.withDefault (Expect.fail "the fill was not handled")
        , test "the Remove cells and their header are pinned to the end; the cells of data are not" <|
            \_ ->
                Expect.all
                    [ \_ -> cellOf attributes start "p1" removeColumn |> Query.has [ S.class "klar-data-grid__cell--pinned-end" ]
                    , \_ -> cellOf attributes start "p1" sku |> Query.hasNot [ S.class "klar-data-grid__cell--pinned-end" ]
                    , \_ ->
                        Grid.view GridMsg attributes start
                            |> Query.fromHtml
                            |> Query.find [ S.attribute (Attr.attribute "role" "columnheader"), S.attribute (Attr.attribute "aria-colindex" "3") ]
                            |> Query.has [ S.class "klar-data-grid__cell--pinned-end" ]
                    ]
                    ()
        , test "the column sticks to the end (a logical side, so also right to left) over an opaque ground, before the tints" <|
            \_ ->
                let
                    ground =
                        String.indexes ".klar-data-grid__cell--pinned-end{background: var(--klar-surface)}" Css.rules

                    selected =
                        String.indexes ".klar-data-grid__cell--selected{" Css.rules
                in
                Expect.all
                    [ \_ ->
                        Css.rules
                            |> String.contains ".klar-data-grid__table--removable .klar-data-grid__cell--pinned-end{position: sticky;inset-inline-end: 0;"
                            |> Expect.equal True
                    , \_ ->
                        case ( ground, selected ) of
                            ( g :: _, t :: _ ) ->
                                Expect.lessThan t g

                            _ ->
                                Expect.fail "a rule is missing"
                    ]
                    ()
        , test "a focused cell of data is scrolled clear of the Remove column: the other cells' focus targets keep its width as scroll margin" <|
            \_ ->
                Css.rules
                    |> String.contains ".klar-data-grid__cell:not(.klar-data-grid__cell--pinned-end) :is(.klar-data-grid__clipboard,.klar-data-grid__input){scroll-margin-inline-end: var(--klar-data-grid-remove-w)}"
                    |> Expect.equal True
        , test "without rowId the grid is read-only and draws no Remove buttons" <|
            \_ ->
                Grid.view GridMsg (List.drop 3 attributes) start
                    |> Query.fromHtml
                    |> Query.findAll [ S.tag "button", S.class "klar-data-grid__remove" ]
                    |> Query.count (Expect.equal 0)
        ]
