module DataGridTest exposing (suite)

{-| Slice 1 of `Klar.DataGrid`: the ARIA of a data grid, one Tab stop and the keys
that move it.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Date as Date
import Klar.Ids as Ids
import Klar.Internal.Removal as Removal
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Product =
    { sku : String, name : String, unit : String }


products : List Product
products =
    List.map (\i -> { sku = "p" ++ String.fromInt i, name = "Product " ++ String.fromInt i, unit = "box" }) (List.range 1 25)


attributes : List Product -> List (Grid.Attribute String Product Grid.Msg)
attributes list =
    [ Grid.ariaLabel "Price list"
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded list)
    , Grid.columns
        [ Grid.text (Grid.columnId "sku") { header = "SKU", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly
        , Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } }
        , Grid.text (Grid.columnId "unit") { header = "Unit", get = .unit, set = \v p -> { p | unit = v } }
        ]
    ]


type Out
    = Inner Grid.Msg
    | Retry


remoteAttributes : Remote.Remote (List Product) -> List (Grid.Attribute String Product Out)
remoteAttributes data =
    [ Grid.ariaLabel "Price list"
    , Grid.rowId Ids.string .sku
    , Grid.remote data
    , Grid.onRetry Retry
    , Grid.columns
        [ Grid.text (Grid.columnId "sku") { header = "SKU", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly
        , Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } }
        , Grid.text (Grid.columnId "unit") { header = "Unit", get = .unit, set = \v p -> { p | unit = v } }
        ]
    ]


remoteView : Remote.Remote (List Product) -> Grid.State String -> Html Out
remoteView data state =
    Grid.view Inner (remoteAttributes data) state


view : Grid.State String -> Html Grid.Msg
view state =
    Grid.view identity (attributes products) state


start : Grid.State String
start =
    Grid.init "prices"


cell : String -> String -> String
cell row column =
    Grid.cellId Ids.string start row (Grid.columnId column)


keyDown : String -> Bool -> ( String, Encode.Value )
keyDown key ctrl =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool ctrl )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


{-| Press a key on a cell and apply the message.
-}
press : String -> String -> String -> Bool -> Grid.State String -> Result String (Grid.State String)
press row column key ctrl state =
    view state
        |> Query.fromHtml
        |> Query.find [ S.id (cell row column) ]
        |> Event.simulate (keyDown key ctrl)
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


{-| Press a key with modifiers on a cell and apply the message.
-}
pressWith : { shift : Bool, mod : Bool } -> String -> String -> String -> Grid.State String -> Result String (Grid.State String)
pressWith mods row column key state =
    view state
        |> Query.fromHtml
        |> Query.find [ S.id (cell row column) ]
        |> Event.simulate
            (Event.custom "keydown"
                (Encode.object
                    [ ( "key", Encode.string key )
                    , ( "ctrlKey", Encode.bool mods.mod )
                    , ( "metaKey", Encode.bool False )
                    , ( "shiftKey", Encode.bool mods.shift )
                    , ( "altKey", Encode.bool False )
                    ]
                )
            )
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


pressOn : List Product -> { shift : Bool, mod : Bool } -> String -> String -> String -> Grid.State String -> Result String (Grid.State String)
pressOn rows mods row column key state =
    Grid.view identity (attributes rows) state
        |> Query.fromHtml
        |> Query.find [ S.id (cell row column) ]
        |> Event.simulate
            (Event.custom "keydown"
                (Encode.object
                    [ ( "key", Encode.string key )
                    , ( "ctrlKey", Encode.bool mods.mod )
                    , ( "metaKey", Encode.bool False )
                    , ( "shiftKey", Encode.bool mods.shift )
                    , ( "altKey", Encode.bool False )
                    ]
                )
            )
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


mouseDownOn : List Product -> { shift : Bool, button : Int } -> String -> String -> Grid.State String -> Result String (Grid.State String)
mouseDownOn rows how row column state =
    Grid.view identity (attributes rows) state
        |> Query.fromHtml
        |> Query.find [ S.id (cell row column) ]
        |> Event.simulate (Event.custom "mousedown" (Encode.object [ ( "shiftKey", Encode.bool how.shift ), ( "button", Encode.int how.button ) ]))
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


shiftPress : String -> String -> String -> Grid.State String -> Result String (Grid.State String)
shiftPress =
    pressWith { shift = True, mod = False }


mouseDown : Bool -> String -> String -> Grid.State String -> Result String (Grid.State String)
mouseDown shift row column state =
    view state
        |> Query.fromHtml
        |> Query.find [ S.id (cell row column) ]
        |> Event.simulate (Event.custom "mousedown" (Encode.object [ ( "shiftKey", Encode.bool shift ) ]))
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


focusOn : String -> String -> Grid.State String -> Result String (Grid.State String)
focusOn row column state =
    view state
        |> Query.fromHtml
        |> Query.find [ S.id (cell row column) ]
        |> Event.simulate Event.focus
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


selectionOf : Grid.State String -> Maybe ( ( String, String ), ( String, String ) )
selectionOf state =
    Grid.selection Ids.string state
        |> Maybe.map (\r -> ( ( r.from.row, Grid.columnName r.from.column ), ( r.to.row, Grid.columnName r.to.column ) ))


expectSelection : Maybe ( ( String, String ), ( String, String ) ) -> Result String (Grid.State String) -> Expect.Expectation
expectSelection expected result =
    result |> Result.map selectionOf |> Expect.equal (Ok expected)


focusedOf : Grid.State String -> Maybe ( String, String )
focusedOf state =
    Grid.focusedCell Ids.string state |> Maybe.map (\c -> ( c.row, Grid.columnName c.column ))


expectMove : String -> String -> String -> Bool -> ( String, String ) -> Expect.Expectation
expectMove row column key ctrl target =
    press row column key ctrl start
        |> Result.map focusedOf
        |> Expect.equal (Ok (Just target))


{-| A key the grid takes (the browser must not type it into the clipboard box or move its
caret) but that changes nothing.
-}
expectInert : String -> String -> String -> Expect.Expectation
expectInert row column key =
    press row column key False start |> Expect.equal (Ok start)


{-| A key that would edit a read-only cell changes nothing and the status line says why.
-}
expectRefused : String -> String -> String -> Expect.Expectation
expectRefused row column key =
    press row column key False start
        |> Result.map
            (\state ->
                ( ( Grid.editing Ids.string state, Grid.changes (attributes products) state |> List.length, Grid.canUndo state )
                , view state |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__status" ] |> Query.has [ S.text "SKU is read-only." ]
                )
            )
        |> (\result ->
                case result of
                    Ok ( facts, said ) ->
                        Expect.all [ \_ -> facts |> Expect.equal ( Nothing, 0, False ), \_ -> said ] ()

                    Err problem ->
                        Expect.fail problem
           )


{-| The Tab stop is the clipboard box inside this cell.
-}
hasStop : String -> Query.Single msg -> Expect.Expectation
hasStop domId html =
    html
        |> Query.find [ S.id domId ]
        |> Query.find [ S.class "klar-data-grid__clipboard" ]
        |> Query.has [ S.tag "textarea", S.attribute (Attr.tabindex 0) ]


expectNoKey : String -> String -> String -> Expect.Expectation
expectNoKey row column key =
    view start
        |> Query.fromHtml
        |> Query.find [ S.id (cell row column) ]
        |> Event.simulate (keyDown key False)
        |> Event.toResult
        |> Expect.err


{-| A key the grid hears (an edit may have started that is not drawn yet) but neither
prevents nor acts on.
-}
expectLeft : String -> String -> String -> Expect.Expectation
expectLeft row column key =
    let
        pressed =
            view start
                |> Query.fromHtml
                |> Query.find [ S.id (cell row column) ]
                |> Event.simulate (keyDown key False)
    in
    Expect.all
        [ \_ -> Event.expectNotPreventDefault pressed
        , \_ -> Event.expectNotStopPropagation pressed
        , \_ -> press row column key False start |> Expect.equal (Ok start)
        ]
        ()


suite : Test
suite =
    describe "Klar.DataGrid"
        [ undoSuite
        , clipboardSuite
        , describe "ARIA"
            [ test "the grid has its role, name and counts (the header row is row 1)" <|
                \_ ->
                    view start
                        |> Query.fromHtml
                        |> Query.find [ S.attribute (Attr.attribute "role" "grid") ]
                        |> Query.has
                            [ S.id "prices-grid"
                            , S.attribute (Attr.attribute "aria-label" "Price list")
                            , S.attribute (Attr.attribute "aria-rowcount" "26")
                            , S.attribute (Attr.attribute "aria-colcount" "3")
                            ]
            , test "headers and cells say their column, rows their index" <|
                \_ ->
                    let
                        html =
                            view start |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> html |> Query.findAll [ S.attribute (Attr.attribute "role" "columnheader") ] |> Query.count (Expect.equal 3)
                        , \_ -> html |> Query.findAll [ S.attribute (Attr.attribute "role" "row") ] |> Query.count (Expect.equal 26)
                        , \_ -> html |> Query.find [ S.id (cell "p2" "unit") ] |> Query.has [ S.attribute (Attr.attribute "aria-colindex" "3"), S.text "box" ]
                        , \_ -> html |> Query.find [ S.id (cell "p2" "sku") ] |> Query.has [ S.attribute (Attr.attribute "aria-readonly" "true") ]
                        , -- the 25 SKU cells and the clipboard box inside the first one
                          \_ -> html |> Query.findAll [ S.attribute (Attr.attribute "aria-readonly" "true") ] |> Query.count (Expect.equal 26)
                        , \_ -> html |> Query.findAll [ S.attribute (Attr.attribute "aria-rowindex" "3") ] |> Query.count (Expect.equal 1)
                        ]
                        ()
            , test "10 000 rows draw (a smoke test: quadratic work would time out here)" <|
                \_ ->
                    let
                        many =
                            List.map (\i -> { sku = "m" ++ String.fromInt i, name = "Item", unit = "box" }) (List.range 1 10000)
                    in
                    Grid.view identity (attributes many) start
                        |> Query.fromHtml
                        |> Query.find [ S.id (cell "m10000" "unit") ]
                        |> Query.has [ S.text "box" ]
            ]
        , describe "one Tab stop"
            [ test "exactly one element is in the Tab order: the clipboard box in the first cell" <|
                \_ ->
                    let
                        html =
                            view start |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> html |> Query.findAll [ S.attribute (Attr.tabindex 0) ] |> Query.count (Expect.equal 1)
                        , \_ -> html |> Query.findAll [ S.tag "textarea", S.attribute (Attr.tabindex 0) ] |> Query.count (Expect.equal 1)
                        , \_ -> hasStop (cell "p1" "sku") html
                        ]
                        ()
            , test "a cell that gets focus becomes the stop" <|
                \_ ->
                    view start
                        |> Query.fromHtml
                        |> Query.find [ S.id (cell "p3" "name") ]
                        |> Event.simulate Event.focus
                        |> Event.toResult
                        |> Result.map (\msg -> Tuple.first (Grid.update msg start))
                        |> Result.map (\state -> view state |> Query.fromHtml |> hasStop (cell "p3" "name"))
                        |> Result.withDefault (Expect.fail "no focus message")
            , test "a stop whose row is gone goes back to the first cell" <|
                \_ ->
                    press "p1" "sku" "ArrowDown" False start
                        |> Result.map
                            (\state ->
                                Grid.view identity (attributes (List.drop 2 products)) state
                                    |> Query.fromHtml
                                    |> hasStop (cell "p3" "sku")
                            )
                        |> Result.withDefault (Expect.fail "no move")
            , test "the stop follows its row when the rows are sorted the other way" <|
                \_ ->
                    press "p1" "sku" "ArrowDown" False start
                        |> Result.map
                            (\state ->
                                Grid.view identity (attributes (List.reverse products)) state
                                    |> Query.fromHtml
                                    |> hasStop (cell "p2" "sku")
                            )
                        |> Result.withDefault (Expect.fail "no move")
            ]
        , describe "keys"
            [ test "the arrows move one cell" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectMove "p2" "name" "ArrowUp" False ( "p1", "name" )
                        , \_ -> expectMove "p2" "name" "ArrowDown" False ( "p3", "name" )
                        , \_ -> expectMove "p2" "name" "ArrowLeft" False ( "p2", "sku" )
                        , \_ -> expectMove "p2" "name" "ArrowRight" False ( "p2", "unit" )
                        ]
                        ()
            , test "Home and End go to the ends of the row, Mod+Home and Mod+End to the ends of the grid" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectMove "p5" "name" "Home" False ( "p5", "sku" )
                        , \_ -> expectMove "p5" "name" "End" False ( "p5", "unit" )
                        , \_ -> expectMove "p5" "name" "Home" True ( "p1", "sku" )
                        , \_ -> expectMove "p5" "name" "End" True ( "p25", "unit" )
                        ]
                        ()
            , test "PageUp and PageDown move ten rows and stop at the ends" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectMove "p5" "name" "PageDown" False ( "p15", "name" )
                        , \_ -> expectMove "p20" "name" "PageDown" False ( "p25", "name" )
                        , \_ -> expectMove "p5" "name" "PageUp" False ( "p1", "name" )
                        ]
                        ()
            , test "a key that goes nowhere changes nothing (it may not move the caret of the clipboard box)" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectInert "p1" "sku" "ArrowUp"
                        , \_ -> expectInert "p1" "sku" "ArrowLeft"
                        , \_ -> expectInert "p25" "unit" "ArrowDown"
                        , \_ -> expectInert "p25" "unit" "ArrowRight"
                        , \_ -> expectInert "p1" "sku" "Home"
                        ]
                        ()
            , test "Tab and the clipboard keys are left to the browser" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectLeft "p3" "name" "Tab"
                        , \_ -> press "p3" "name" "c" True start |> Result.map (always ()) |> Expect.err
                        , \_ -> press "p3" "name" "v" True start |> Result.map (always ()) |> Expect.err
                        , \_ -> press "p3" "name" "x" True start |> Result.map (always ()) |> Expect.err
                        ]
                        ()
            ]
        , describe "range selection"
            [ test "no range at the start" <|
                \_ -> selectionOf start |> Expect.equal Nothing
            , test "Shift+Arrow extends from the cell where the key was pressed" <|
                \_ ->
                    shiftPress "p2" "name" "ArrowRight" start
                        |> expectSelection (Just ( ( "p2", "name" ), ( "p2", "unit" ) ))
            , test "Shift+Arrow moves the focus and keeps the anchor" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowDown" start
                        |> Result.andThen (shiftPress "p2" "name" "ArrowDown")
                        |> Result.andThen (shiftPress "p3" "name" "ArrowRight")
                        |> Result.map (\state -> ( selectionOf state, focusedOf state ))
                        |> Expect.equal (Ok ( Just ( ( "p1", "name" ), ( "p3", "unit" ) ), Just ( "p3", "unit" ) ))
            , test "the range shrinks when Shift+Arrow goes back to the anchor" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowDown" start
                        |> Result.andThen (shiftPress "p2" "name" "ArrowUp")
                        |> expectSelection Nothing
            , test "Shift+Home, Shift+End, Shift+PageDown and Mod+Shift+End extend too" <|
                \_ ->
                    Expect.all
                        [ \_ -> shiftPress "p5" "name" "Home" start |> expectSelection (Just ( ( "p5", "name" ), ( "p5", "sku" ) ))
                        , \_ -> shiftPress "p5" "name" "End" start |> expectSelection (Just ( ( "p5", "name" ), ( "p5", "unit" ) ))
                        , \_ -> shiftPress "p5" "name" "PageDown" start |> expectSelection (Just ( ( "p5", "name" ), ( "p15", "name" ) ))
                        , \_ -> pressWith { shift = True, mod = True } "p5" "name" "End" start |> expectSelection (Just ( ( "p5", "name" ), ( "p25", "unit" ) ))
                        , \_ -> pressWith { shift = True, mod = True } "p5" "name" "ArrowDown" start |> expectSelection (Just ( ( "p5", "name" ), ( "p25", "name" ) ))
                        ]
                        ()
            , test "Shift+Arrow where the focus cannot go changes nothing" <|
                \_ ->
                    shiftPress "p1" "sku" "ArrowUp" start |> Expect.equal (Ok start)
            , test "a plain arrow collapses the range and moves one cell" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowDown" start
                        |> Result.andThen (press "p2" "name" "ArrowDown" False)
                        |> Result.map (\state -> ( selectionOf state, focusedOf state ))
                        |> Expect.equal (Ok ( Nothing, Just ( "p3", "name" ) ))
            , test "Escape collapses the range and keeps the focus cell" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowDown" start
                        |> Result.andThen (press "p2" "name" "Escape" False)
                        |> Result.map (\state -> ( selectionOf state, focusedOf state ))
                        |> Expect.equal (Ok ( Nothing, Just ( "p2", "name" ) ))
            , test "Escape with no range is left to the page" <|
                \_ -> expectLeft "p2" "name" "Escape"
            , test "Mod+A selects every cell and the focus stays on its cell" <|
                \_ ->
                    focusOn "p3" "name" start
                        |> Result.andThen (press "p3" "name" "a" True)
                        |> Result.map (\state -> ( selectionOf state, focusedOf state ))
                        |> Expect.equal (Ok ( Just ( ( "p1", "sku" ), ( "p25", "unit" ) ), Just ( "p3", "name" ) ))
            , test "Mod+A says how many cells are selected" <|
                \_ ->
                    focusOn "p3" "name" start
                        |> Result.andThen (press "p3" "name" "a" True)
                        |> says "75 cells selected."
            , test "Mod+Shift+Space selects every cell too" <|
                \_ ->
                    focusOn "p3" "name" start
                        |> Result.andThen (pressWith { shift = True, mod = True } "p3" "name" " ")
                        |> Result.map (\state -> ( selectionOf state, focusedOf state ))
                        |> Expect.equal (Ok ( Just ( ( "p1", "sku" ), ( "p25", "unit" ) ), Just ( "p3", "name" ) ))
            , test "a Shift+Arrow after Mod+A shrinks the box at its far corner and the focus stays" <|
                \_ ->
                    focusOn "p3" "name" start
                        |> Result.andThen (press "p3" "name" "a" True)
                        |> Result.andThen (shiftPress "p3" "name" "ArrowUp")
                        |> Result.map (\state -> ( selectionOf state, focusedOf state ))
                        |> Expect.equal (Ok ( Just ( ( "p1", "sku" ), ( "p24", "unit" ) ), Just ( "p3", "name" ) ))
            , test "Mod+Space selects the column and the focus stays on its cell" <|
                \_ ->
                    focusOn "p3" "name" start
                        |> Result.andThen (pressWith { shift = False, mod = True } "p3" "name" " ")
                        |> Result.map (\state -> ( selectionOf state, focusedOf state, Grid.editing Ids.string state ))
                        |> Expect.equal (Ok ( Just ( ( "p1", "name" ), ( "p25", "name" ) ), Just ( "p3", "name" ), Nothing ))
            , test "Mod+Space says how many cells are selected, and they are aria-selected" <|
                \_ ->
                    focusOn "p3" "name" start
                        |> Result.andThen (pressWith { shift = False, mod = True } "p3" "name" " ")
                        |> Expect.all
                            [ says "25 cells selected."
                            , Result.map (\state -> view state |> Query.fromHtml |> Query.findAll [ S.attribute (Attr.attribute "aria-selected" "true") ] |> Query.count (Expect.equal 25))
                                >> Result.withDefault (Expect.fail "no state")
                            ]
            , test "Tab after Mod+Space moves down the column inside it (one column: Tab and Enter both go down)" <|
                \_ ->
                    focusOn "p3" "name" start
                        |> Result.andThen (pressWith { shift = False, mod = True } "p3" "name" " ")
                        |> Result.andThen (pressWith { shift = False, mod = False } "p3" "name" "Tab")
                        |> Result.map (\state -> ( selectionOf state, focusedOf state ))
                        |> Expect.equal (Ok ( Just ( ( "p1", "name" ), ( "p25", "name" ) ), Just ( "p4", "name" ) ))
            , test "Mod+A with Caps Lock (an upper case key) selects every cell" <|
                \_ ->
                    press "p3" "name" "A" True start
                        |> expectSelection (Just ( ( "p1", "sku" ), ( "p25", "unit" ) ))
            , test "Shift+click extends from the focused cell" <|
                \_ ->
                    focusOn "p1" "sku" start
                        |> Result.andThen (mouseDown True "p3" "unit")
                        |> Result.map (\state -> ( selectionOf state, focusedOf state ))
                        |> Expect.equal (Ok ( Just ( ( "p1", "sku" ), ( "p3", "unit" ) ), Just ( "p3", "unit" ) ))
            , test "Shift+click with no focused cell extends from the first cell, which holds the Tab stop" <|
                \_ ->
                    mouseDown True "p2" "name" start
                        |> expectSelection (Just ( ( "p1", "sku" ), ( "p2", "name" ) ))
            , test "the focus event that follows a Shift+click keeps the range" <|
                \_ ->
                    focusOn "p1" "sku" start
                        |> Result.andThen (mouseDown True "p3" "unit")
                        |> Result.andThen (focusOn "p3" "unit")
                        |> expectSelection (Just ( ( "p1", "sku" ), ( "p3", "unit" ) ))
            , test "a plain click (mouse down without Shift) is left to the browser's focus" <|
                \_ ->
                    mouseDown False "p3" "unit" start |> Result.map (always ()) |> Expect.err
            , test "focus on another cell (a plain click) ends the range" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowDown" start
                        |> Result.andThen (focusOn "p9" "name")
                        |> expectSelection Nothing
            , test "editing the focused cell keeps the range (its Enter and Tab move inside it)" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowDown" start
                        |> Result.andThen (press "p2" "name" "F2" False)
                        |> expectSelection (Just ( ( "p1", "name" ), ( "p2", "name" ) ))
            , test "the grid is multiselectable" <|
                \_ ->
                    view start
                        |> Query.fromHtml
                        |> Query.find [ S.attribute (Attr.attribute "role" "grid") ]
                        |> Query.has [ S.attribute (Attr.attribute "aria-multiselectable" "true") ]
            , test "with no range every cell says aria-selected false" <|
                \_ ->
                    let
                        html =
                            view start |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> html |> Query.findAll [ S.attribute (Attr.attribute "aria-selected" "false") ] |> Query.count (Expect.equal 75)
                        , \_ -> html |> Query.findAll [ S.attribute (Attr.attribute "aria-selected" "true") ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "the cells of the range say aria-selected true and carry the selected classes" <|
                \_ ->
                    case shiftPress "p1" "name" "ArrowDown" start |> Result.andThen (shiftPress "p2" "name" "ArrowRight") of
                        Ok state ->
                            let
                                html =
                                    view state |> Query.fromHtml

                                selected row column =
                                    html |> Query.find [ S.id (cell row column) ]
                            in
                            Expect.all
                                [ \_ -> html |> Query.findAll [ S.attribute (Attr.attribute "aria-selected" "true") ] |> Query.count (Expect.equal 4)
                                , \_ -> selected "p1" "name" |> Query.has [ S.attribute (Attr.attribute "aria-selected" "true"), S.class "klar-data-grid__cell--selected", S.class "klar-data-grid__cell--selected-top", S.class "klar-data-grid__cell--selected-start" ]
                                , \_ -> selected "p2" "unit" |> Query.has [ S.attribute (Attr.attribute "aria-selected" "true"), S.class "klar-data-grid__cell--selected-bottom", S.class "klar-data-grid__cell--selected-end" ]
                                , \_ -> selected "p1" "unit" |> Query.has [ S.class "klar-data-grid__cell--selected-top", S.class "klar-data-grid__cell--selected-end" ]
                                , \_ -> selected "p1" "sku" |> Query.has [ S.attribute (Attr.attribute "aria-selected" "false") ]
                                , \_ -> selected "p3" "name" |> Query.has [ S.attribute (Attr.attribute "aria-selected" "false") ]
                                , \_ -> selected "p1" "sku" |> Query.hasNot [ S.class "klar-data-grid__cell--selected" ]
                                ]
                                ()

                        Err message ->
                            Expect.fail message
            , test "a range whose row is gone is no range" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowDown" start
                        |> Result.map
                            (\state ->
                                Grid.view identity (attributes (List.drop 2 products)) state
                                    |> Query.fromHtml
                                    |> Query.findAll [ S.attribute (Attr.attribute "aria-selected" "true") ]
                                    |> Query.count (Expect.equal 0)
                            )
                        |> Result.withDefault (Expect.fail "no move")
            , test "Delete and Backspace on a range empty its cells and start no edit" <|
                \_ ->
                    let
                        ranged =
                            shiftPress "p1" "name" "ArrowDown" start
                    in
                    Expect.all
                        [ \_ -> ranged |> Result.andThen (press "p2" "name" "Delete" False) |> Result.map typedNames |> Expect.equal (Ok [ ( "p1", "" ), ( "p2", "" ) ])
                        , \_ -> ranged |> Result.andThen (press "p2" "name" "Backspace" False) |> Result.map (\state -> ( typedNames state, Grid.editing Ids.string state )) |> Expect.equal (Ok ( [ ( "p1", "" ), ( "p2", "" ) ], Nothing ))
                        , \_ -> ranged |> Result.andThen (press "p2" "name" "Delete" False) |> expectSelection (Just ( ( "p1", "name" ), ( "p2", "name" ) ))
                        ]
                        ()
            , test "Shift+Arrow with a stale anchor (its row is gone) starts a new range from the cell" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowDown" start
                        |> Result.andThen (pressOn (List.drop 1 products) { shift = True, mod = False } "p2" "name" "ArrowDown")
                        |> Result.map
                            (\state ->
                                ( selectionOf state
                                , Grid.view identity (attributes (List.drop 1 products)) state
                                    |> Query.fromHtml
                                    |> Query.findAll [ S.attribute (Attr.attribute "aria-selected" "true") ]
                                    |> Query.count (Expect.equal 2)
                                )
                            )
                        |> Result.map (\( sel, count ) -> Expect.all [ \_ -> Expect.equal (Just ( ( "p2", "name" ), ( "p3", "name" ) )) sel, \_ -> count ] ())
                        |> Result.withDefault (Expect.fail "no move")
            , test "Shift+click with a stale anchor starts from the focused cell" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowDown" start
                        |> Result.andThen (mouseDownOn (List.drop 1 products) { shift = True, button = 0 } "p4" "name")
                        |> expectSelection (Just ( ( "p2", "name" ), ( "p4", "name" ) ))
            , test "a plain click on the focused cell ends the range" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowDown" start
                        |> Result.andThen (mouseDownOn products { shift = False, button = 0 } "p2" "name")
                        |> expectSelection Nothing
            , test "Shift+right-click does not extend the range" <|
                \_ ->
                    mouseDownOn products { shift = True, button = 2 } "p3" "unit" start |> Result.map (always ()) |> Expect.err
            , test "keys without Shift behave as before with a range in the state" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowDown" start
                        |> Result.andThen (press "p2" "name" "ArrowUp" False)
                        |> expectSelection Nothing
            ]
        , describe "focus after a removal (Klar.Internal.Removal)"
            [ test "goes to the next row" <|
                \_ -> Removal.neighbour [ "p1", "p2", "p3", "p4" ] "p3" |> Expect.equal (Just "p4")
            , test "goes to the row before when the last row is removed" <|
                \_ -> Removal.neighbour [ "p1", "p2", "p3" ] "p3" |> Expect.equal (Just "p2")
            , test "goes nowhere when no row is left" <|
                \_ -> Removal.neighbour [ "p1" ] "p1" |> Expect.equal Nothing
            , test "goes nowhere when the removed row is not among the rows, or the keys repeat" <|
                \_ -> ( Removal.neighbour [ "p1", "p2" ] "gone", Removal.neighbour [ "p1", "p1", "p2" ] "p1" ) |> Expect.equal ( Nothing, Nothing )
            ]
        , describe "editing"
            [ test "Enter starts editing with the cell's text in a labelled text box" <|
                \_ ->
                    press "p2" "name" "Enter" False start
                        |> Result.map (\state -> view state |> Query.fromHtml |> Query.find [ S.id (input "p2" "name") ] |> Query.has [ S.attribute (Attr.value "Product 2"), S.attribute (Attr.attribute "aria-label" "Product") ])
                        |> Result.withDefault (Expect.fail "no start")
            , test "a printable key starts editing with that key as the text" <|
                \_ ->
                    press "p2" "name" "x" False start
                        |> Result.map (\state -> view state |> Query.fromHtml |> Query.find [ S.id (input "p2" "name") ] |> Query.has [ S.attribute (Attr.value "x") ])
                        |> Result.withDefault (Expect.fail "no start")
            , test "one printable key and Enter: the key is the new value" <|
                \_ ->
                    press "p2" "name" "x" False start
                        |> Result.andThen (on (input "p2" "name") (keyDown "Enter" False))
                        |> Result.map (\state -> Grid.changes (attributes products) state |> List.map (\c -> ( c.id, c.after.name )))
                        |> Expect.equal (Ok [ ( "p2", "x" ) ])
            , test "Delete empties the cell at once, without editing" <|
                \_ ->
                    press "p2" "name" "Delete" False start
                        |> Result.map (\state -> ( Grid.editing Ids.string state, Grid.changes (attributes products) state |> List.map (\c -> ( c.id, c.after.name )) ))
                        |> Expect.equal (Ok ( Nothing, [ ( "p2", "" ) ] ))
            , test "Delete and Backspace on a read-only cell change nothing and say why" <|
                \_ -> Expect.all [ \_ -> expectRefused "p2" "sku" "Delete", \_ -> expectRefused "p2" "sku" "Backspace" ] ()
            , test "Backspace and Enter empty the cell" <|
                \_ ->
                    press "p2" "name" "Backspace" False start
                        |> Result.andThen (on (input "p2" "name") (keyDown "Enter" False))
                        |> Result.map (\state -> Grid.changes (attributes products) state |> List.map (\c -> ( c.id, c.after.name )))
                        |> Expect.equal (Ok [ ( "p2", "" ) ])
            , test "Mod+Arrow keys go to the edges of the grid" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectMove "p5" "name" "ArrowUp" True ( "p1", "name" )
                        , \_ -> expectMove "p5" "name" "ArrowDown" True ( "p25", "name" )
                        , \_ -> expectMove "p5" "name" "ArrowLeft" True ( "p5", "sku" )
                        , \_ -> expectMove "p5" "name" "ArrowRight" True ( "p5", "unit" )
                        ]
                        ()
            , test "a value typed back to the row's own leaves nothing typed" <|
                \_ ->
                    edit "p2" "name" "Product 2" "Enter" False
                        |> Result.map
                            (\state ->
                                Expect.all
                                    [ \_ -> Grid.changes (attributes products) state |> Expect.equal []
                                    , \_ ->
                                        -- a refresh of the row shows through
                                        Grid.view identity (attributes (List.map (\p -> { p | name = p.name ++ "b" }) products)) state
                                            |> Query.fromHtml
                                            |> Query.find [ S.id (cell "p2" "name") ]
                                            |> Query.has [ S.text "Product 2b" ]
                                    ]
                                    ()
                            )
                        |> Result.withDefault (Expect.fail "no edit")
            , test "Escape after a revert does not bring the discarded text back" <|
                \_ ->
                    edit "p2" "name" "A" "Enter" False
                        |> Result.andThen (press "p2" "name" "Enter" False)
                        |> Result.map (Grid.revertRow Ids.string "p2")
                        |> Result.andThen (on (input "p2" "name") (keyDown "Escape" False))
                        |> Result.map (Grid.changes (attributes products))
                        |> Expect.equal (Ok [])
            , test "a grid with no rows keeps a Tab stop on its first header" <|
                \_ ->
                    Grid.view identity (attributes []) start
                        |> Query.fromHtml
                        |> Query.findAll [ S.attribute (Attr.tabindex 0) ]
                        |> Expect.all
                            [ Query.count (Expect.equal 1)
                            , Query.first >> Query.has [ S.attribute (Attr.attribute "role" "columnheader"), S.text "SKU" ]
                            ]
            , test "without rowId every column is read-only" <|
                \_ ->
                    Grid.view identity [ Grid.remote (Remote.Loaded products), Grid.columns [ Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } } ] ] start
                        |> Query.fromHtml
                        |> Query.find [ S.id (cell "0" "name") ]
                        |> Query.has [ S.attribute (Attr.attribute "aria-readonly" "true") ]
            , test "without rowId the grid is aria-readonly, marks the problem and shows no text" <|
                \_ ->
                    Grid.view identity [ Grid.remote (Remote.Loaded products), Grid.columns [ Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } } ] ] start
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ S.attribute (Attr.attribute "data-klar-problem" "no-row-id") ]
                            , Query.find [ S.attribute (Attr.attribute "role" "grid") ] >> Query.has [ S.attribute (Attr.attribute "aria-readonly" "true") ]
                            , Query.hasNot [ S.containing [ S.text "No cell can be edited" ] ]
                            ]
            , test "with rowId there is no problem mark" <|
                \_ ->
                    view start
                        |> Query.fromHtml
                        |> Query.hasNot [ S.attribute (Attr.attribute "data-klar-problem" "no-row-id") ]
            , test "a column id gives back the text it was made from" <|
                \_ ->
                    Grid.columnName (Grid.columnId "price") |> Expect.equal "price"
            , test "Loading shows an aria-busy skeleton and no grid" <|
                \_ ->
                    Expect.all
                        [ Query.has [ S.class "klar-data-grid__skeleton" ]
                        , Query.find [ S.class "klar-data-grid__skeleton" ] >> Query.has [ S.attribute (Attr.attribute "aria-busy" "true") ]
                        , Query.find [ S.attribute (Attr.attribute "role" "status"), S.containing [ S.text "Loading" ] ] >> Query.has [ S.text "Loading" ]
                        , -- only the skeleton is busy, not the root that holds the status
                          Query.findAll [ S.attribute (Attr.attribute "aria-busy" "true") ] >> Query.count (Expect.equal 1)
                        , Query.hasNot [ S.attribute (Attr.attribute "role" "grid") ]
                        ]
                        (remoteView Remote.Loading start |> Query.fromHtml)
            , test "without remote the grid shows the loading skeleton" <|
                \_ ->
                    Grid.view Inner [ Grid.rowId Ids.string .sku, Grid.columns [ Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } } ] ] start
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ S.class "klar-data-grid__skeleton" ]
                            , Query.hasNot [ S.attribute (Attr.attribute "role" "grid") ]
                            ]
            , test "Failed shows Try again, which sends the retry message" <|
                \_ ->
                    let
                        html =
                            remoteView (Remote.Failed (Remote.problem Remote.network)) start |> Query.fromHtml
                    in
                    Expect.all
                        [ Query.has [ S.text "Try again" ]
                        , \q ->
                            q
                                |> Query.find [ S.tag "button", S.containing [ S.text "Try again" ] ]
                                |> Event.simulate Event.click
                                |> Event.expect Retry
                        ]
                        html
            , test "the grid's id is on the root in every state" <|
                \_ ->
                    Expect.all
                        (List.map
                            (\data -> \_ -> remoteView data start |> Query.fromHtml |> Query.has [ S.id "prices", S.attribute (Attr.tabindex -1) ])
                            [ Remote.Loading, Remote.Failed (Remote.problem Remote.network), Remote.Loaded products, Remote.Loaded [] ]
                        )
                        ()
            , test "Loaded [] says there are no rows and keeps the header" <|
                \_ ->
                    remoteView (Remote.Loaded []) start
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ S.text "No rows", S.text "SKU" ]
                            , Query.hasNot [ S.attribute (Attr.attribute "role" "gridcell") ]
                            ]
            , test "refreshing Kept rows draw the same grid, busy" <|
                \_ ->
                    remoteView (Remote.refresh (Remote.Loaded products)) start
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ S.attribute (Attr.attribute "role" "grid"), S.class "klar-refreshing", S.id (cell "p2" "name") ]
                            , Query.has [ S.attribute (Attr.attribute "aria-busy" "true") ]
                            ]
            , test "a typed edit survives Loading and Failed and comes back with the rows" <|
                \_ ->
                    edit "p2" "name" "Crate" "Enter" False
                        |> Result.map
                            (\state ->
                                let
                                    names data =
                                        Grid.changes (remoteAttributes data) state |> List.map (\c -> ( c.id, c.after.name ))
                                in
                                ( names Remote.Loading, names (Remote.Failed (Remote.problem Remote.network)), names (Remote.Loaded products) )
                            )
                        |> Expect.equal (Ok ( [], [], [ ( "p2", "Crate" ) ] ))
            , test "canSave is True and accept leaves the state with no rows" <|
                \_ ->
                    edit "p2" "name" "Crate" "Enter" False
                        |> Result.map
                            (\state ->
                                ( Grid.canSave (remoteAttributes Remote.Loading) state
                                , Grid.changes (remoteAttributes (Remote.Loaded products)) (Grid.accept (remoteAttributes Remote.Loading) state) |> List.length
                                )
                            )
                        |> Expect.equal (Ok ( True, 1 ))
            , test "a read-only cell does not start editing, and the status line says why" <|
                \_ ->
                    Expect.all [ \_ -> expectRefused "p2" "sku" "Enter", \_ -> expectRefused "p2" "sku" "F2", \_ -> expectRefused "p2" "sku" "x", \_ -> expectRefused "p2" "sku" " " ] ()
            , test "typed text and Enter: the row is a change, the focus moves down" <|
                \_ ->
                    edit "p2" "name" "Crate" "Enter" False
                        |> Result.map
                            (\state ->
                                Expect.all
                                    [ \_ -> Grid.changes (attributes products) state |> List.map (\c -> ( c.id, c.after.name, List.map Grid.columnName c.columns )) |> Expect.equal [ ( "p2", "Crate", [ "name" ] ) ]
                                    , \_ -> focusedOf state |> Expect.equal (Just ( "p3", "name" ))
                                    , \_ -> Grid.editing Ids.string state |> Expect.equal Nothing
                                    , \_ -> view state |> Query.fromHtml |> Query.find [ S.id (cell "p2" "name") ] |> Query.has [ S.class "klar-data-grid__cell--changed", S.text "Crate", S.text "(changed)" ]
                                    ]
                                    ()
                            )
                        |> Result.withDefault (Expect.fail "no edit")
            , test "Shift+Tab passes over the read-only column to the row above" <|
                \_ -> edit "p2" "name" "A" "Tab" True |> Result.map focusedOf |> Expect.equal (Ok (Just ( "p1", "unit" )))
            , test "Tab keeps the text and moves right, wrapping to the next row past read-only cells" <|
                \_ ->
                    Expect.all
                        [ \_ -> edit "p2" "name" "A" "Tab" False |> Result.map focusedOf |> Expect.equal (Ok (Just ( "p2", "unit" )))
                        , \_ -> edit "p2" "unit" "kg" "Tab" False |> Result.map focusedOf |> Expect.equal (Ok (Just ( "p3", "name" )))
                        ]
                        ()
            , test "Escape puts the text back and no change is left" <|
                \_ ->
                    edit "p2" "name" "Crate" "Escape" False
                        |> Result.map (\state -> ( Grid.changes (attributes products) state |> List.length, Grid.editing Ids.string state ))
                        |> Expect.equal (Ok ( 0, Nothing ))
            , test "leaving the text box keeps the text" <|
                \_ ->
                    typeIn "p2" "name" "Crate"
                        |> Result.andThen (on (input "p2" "name") Event.blur)
                        |> Result.map (\state -> Grid.changes (attributes products) state |> List.map .id)
                        |> Expect.equal (Ok [ "p2" ])
            , test "the typed text is kept as typed and follows its row when sorted" <|
                \_ ->
                    edit "p2" "unit" "  12,50 " "Enter" False
                        |> Result.map (\state -> Grid.view identity (attributes (List.reverse products)) state |> Query.fromHtml |> Query.find [ S.id (cell "p2" "unit") ] |> Query.has [ S.text "  12,50 " ])
                        |> Result.withDefault (Expect.fail "no edit")
            , test "text equal to the row's own value is no change" <|
                \_ ->
                    edit "p2" "name" "Product 2" "Enter" False
                        |> Result.map (\state -> Grid.changes (attributes products) state)
                        |> Expect.equal (Ok [])
            , test "revertRow and revertAll forget the typed text" <|
                \_ ->
                    edit "p2" "name" "Crate" "Enter" False
                        |> Result.map
                            (\state ->
                                ( Grid.changes (attributes products) (Grid.revertRow Ids.string "p2" state) |> List.length
                                , Grid.changes (attributes products) (Grid.revertAll state) |> List.length
                                )
                            )
                        |> Expect.equal (Ok ( 0, 0 ))
            , test "the changed mark speaks Norwegian with Norwegian settings" <|
                \_ ->
                    edit "p2" "name" "Kasse" "Enter" False
                        |> Result.map (\state -> Grid.view identity (Grid.settings (Settings.withLocale Locale.nb Settings.default) :: attributes products) state |> Query.fromHtml |> Query.has [ S.text "(endret)" ])
                        |> Result.withDefault (Expect.fail "no edit")
            ]
        , describe "review fixes"
            [ test "Enter on the last row ends the edit on its own cell, which keeps the focus" <|
                \_ ->
                    edit "p25" "name" "Last" "Enter" False
                        |> Result.map (\state -> ( focusedOf state, Grid.editing Ids.string state ))
                        |> Expect.equal (Ok ( Just ( "p25", "name" ), Nothing ))
            , test "Enter, Enter down a column pins no copy of the row's value" <|
                \_ ->
                    press "p2" "name" "Enter" False start
                        |> Result.andThen (on (input "p2" "name") (keyDown "Enter" False))
                        |> Result.map
                            (\state ->
                                -- the application's value changes afterwards: the cell shows it
                                Grid.view identity (attributes (List.map (\p -> { p | name = p.name ++ " (new)" }) products)) state
                                    |> Query.fromHtml
                                    |> Query.find [ S.id (cell "p2" "name") ]
                                    |> Query.has [ S.text "Product 2 (new)" ]
                            )
                        |> Result.withDefault (Expect.fail "no edit")
            , test "a key that comes before the text box has the focus is added, not lost" <|
                \_ ->
                    let
                        second =
                            view start |> Query.fromHtml |> Query.find [ S.id (cell "p2" "name") ] |> Event.simulate (keyDown "b" False) |> Event.toResult
                    in
                    Result.map2 (\state msg -> Tuple.first (Grid.update msg state)) (press "p2" "name" "a" False start) second
                        |> Result.map (\state -> view state |> Query.fromHtml |> Query.find [ S.id (input "p2" "name") ] |> Query.has [ S.attribute (Attr.value "ab") ])
                        |> Result.withDefault (Expect.fail "no edit")
            , test "AltGr characters start editing" <|
                \_ ->
                    view start
                        |> Query.fromHtml
                        |> Query.find [ S.id (cell "p2" "name") ]
                        |> Event.simulate
                            (Event.custom "keydown"
                                (Encode.object [ ( "key", Encode.string "@" ), ( "ctrlKey", Encode.bool True ), ( "metaKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "altKey", Encode.bool True ) ])
                            )
                        |> Event.toResult
                        |> Result.map (\msg -> Grid.update msg start |> Tuple.first |> Grid.editing Ids.string)
                        |> Expect.equal (Ok (Just { row = "p2", column = Grid.columnId "name" }))
            , test "a double click starts editing with the cell's text" <|
                \_ ->
                    on (cell "p2" "name") (Event.custom "dblclick" (Encode.object [])) start
                        |> Result.map (\state -> view state |> Query.fromHtml |> Query.find [ S.id (input "p2" "name") ] |> Query.has [ S.attribute (Attr.value "Product 2") ])
                        |> Result.withDefault (Expect.fail "no edit")
            , test "the second press of a double click starts editing (its dblclick may never come)" <|
                \_ ->
                    on (cell "p2" "name") (Event.custom "mousedown" (Encode.object [ ( "shiftKey", Encode.bool False ), ( "button", Encode.int 0 ), ( "detail", Encode.int 2 ) ])) start
                        |> Result.map (\state -> view state |> Query.fromHtml |> Query.find [ S.id (input "p2" "name") ] |> Query.has [ S.attribute (Attr.value "Product 2") ])
                        |> Result.withDefault (Expect.fail "no edit")
            , test "a first press does not start editing" <|
                \_ ->
                    on (cell "p2" "name") (Event.custom "mousedown" (Encode.object [ ( "shiftKey", Encode.bool False ), ( "button", Encode.int 0 ), ( "detail", Encode.int 1 ) ])) start
                        |> Result.toMaybe
                        |> Maybe.andThen (Grid.editing Ids.string)
                        |> Expect.equal Nothing
            , test "revertAll keeps the cell being edited and its text" <|
                \_ ->
                    typeIn "p2" "name" "Crate"
                        |> Result.map (\state -> Grid.revertAll state |> Grid.editing Ids.string)
                        |> Expect.equal (Ok (Just { row = "p2", column = Grid.columnId "name" }))
            , test "accept forgets what the saved rows now hold and keeps what was typed since" <|
                \_ ->
                    edit "p2" "name" "Crate" "Enter" False
                        |> Result.andThen (\state -> press "p3" "name" "Enter" False state)
                        |> Result.andThen (on (input "p3" "name") (Event.input "Box"))
                        |> Result.andThen (on (input "p3" "name") (keyDown "Enter" False))
                        |> Result.map
                            (\state ->
                                let
                                    saved =
                                        List.map
                                            (\p ->
                                                if p.sku == "p2" then
                                                    { p | name = "Crate" }

                                                else
                                                    p
                                            )
                                            products
                                in
                                Grid.accept (attributes saved) state
                                    |> Grid.changes (attributes saved)
                                    |> List.map (\c -> ( c.id, c.after.name ))
                            )
                        |> Expect.equal (Ok [ ( "p3", "Box" ) ])
            , test "accept forgets the text of a row that is gone, so it does not come back with it" <|
                \_ ->
                    edit "p2" "name" "Crate" "Enter" False
                        |> Result.map
                            (\state ->
                                Grid.accept (attributes (List.filter (\p -> p.sku /= "p2") products)) state
                                    |> Grid.changes (attributes products)
                            )
                        |> Expect.equal (Ok [])
            , test "accept compares numbers by value, not by how they were typed" <|
                \_ ->
                    lineEdit Locale.nb "l1" "price" "2000,250"
                        |> Result.map
                            (\state ->
                                let
                                    saved =
                                        List.map
                                            (\l ->
                                                if l.id == "l1" then
                                                    { l | price = Just 2000.25 }

                                                else
                                                    l
                                            )
                                            lines

                                    attrs =
                                        [ Grid.settings (Settings.withLocale Locale.nb Settings.default), Grid.rowId Ids.string .id, Grid.remote (Remote.Loaded saved) ] ++ List.drop 3 (lineAttributes Locale.nb)
                                in
                                Grid.accept attrs state |> Grid.changes attrs |> List.length
                            )
                        |> Expect.equal (Ok 0)
            , test "without rowId the rows are known by their position, each cell its own id" <|
                \_ ->
                    Grid.view identity (List.filter (\_ -> True) [ Grid.remote (Remote.Loaded products), Grid.columns [ Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } } ] ]) start
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.findAll [ S.id (cell "0" "name") ] >> Query.count (Expect.equal 1)
                            , Query.find [ S.id (cell "24" "name") ] >> Query.has [ S.text "Product 25" ]
                            ]
            , test "another cell taking the focus ends an edit whose text box is gone" <|
                \_ ->
                    typeIn "p2" "name" "Crate"
                        |> Result.andThen (on (cell "p3" "unit") Event.focus)
                        |> Result.map (\state -> ( Grid.editing Ids.string state, Grid.changes (attributes products) state |> List.map .id ))
                        |> Expect.equal (Ok ( Nothing, [ "p2" ] ))
            , test "row and column keys that hold the separator never share a cell id" <|
                \_ ->
                    Grid.cellId Ids.string start "a-unit" (Grid.columnId "price") |> Expect.notEqual (Grid.cellId Ids.string start "a" (Grid.columnId "unit-price"))
            ]
        , describe "number columns"
            [ test "a number is shown as the language writes it, at the end of the cell" <|
                \_ ->
                    lineView Locale.en Grid.revertAll
                        |> Query.fromHtml
                        |> Query.find [ S.id (lineCell "l1" "price") ]
                        |> Query.has [ S.text "1,234.5", S.class "klar-data-grid__cell--numeric" ]
            , test "typed text is read in the language of settings" <|
                \_ ->
                    lineEdit Locale.nb "l1" "price" "2 000,25"
                        |> Result.map (\state -> Grid.changes (lineAttributes Locale.nb) state |> List.map (\c -> c.after.price))
                        |> Expect.equal (Ok [ Just 2000.25 ])
            , test "text that is not a number is a problem, kept as typed, tied to the cell" <|
                \_ ->
                    lineEdit Locale.en "l1" "price" "abc"
                        |> Result.map
                            (\state ->
                                Expect.all
                                    [ \_ -> Grid.problems (lineAttributes Locale.en) state |> Expect.equal [ { id = "l1", column = Grid.columnId "price", typed = "abc", problem = "Must be a number" } ]
                                    , \_ -> Grid.canSave (lineAttributes Locale.en) state |> Expect.equal False
                                    , \_ -> Grid.changes (lineAttributes Locale.en) state |> Expect.equal []
                                    , \_ ->
                                        lineHtml Locale.en state
                                            |> Query.find [ S.id (lineCell "l1" "price") ]
                                            |> Query.has [ S.text "abc", S.attribute (Attr.attribute "aria-invalid" "true"), S.attribute (Attr.attribute "aria-describedby" (lineCell "l1" "price" ++ "_-_problem")) ]
                                    , \_ -> lineHtml Locale.en state |> Query.find [ S.id (lineCell "l1" "price" ++ "_-_problem") ] |> Query.has [ S.text "Must be a number" ]
                                    ]
                                    ()
                            )
                        |> Result.withDefault (Expect.fail "no edit")
            , test "the unclear 10.000 is refused in Norwegian" <|
                \_ ->
                    lineEdit Locale.nb "l1" "price" "10.000"
                        |> Result.map (\state -> Grid.problems (lineAttributes Locale.nb) state |> List.map (\p -> String.startsWith "Uklart skilletegn" p.problem))
                        |> Expect.equal (Ok [ True ])
            , test "whole, range and required give the texts of the form rules" <|
                \_ ->
                    Expect.all
                        [ \_ -> lineEdit Locale.en "l1" "qty" "2.5" |> Result.map (problemTexts Locale.en) |> Expect.equal (Ok [ "Must be a whole number" ])
                        , \_ -> lineEdit Locale.en "l1" "price" "-1" |> Result.map (problemTexts Locale.en) |> Expect.equal (Ok [ "Must be between 0 and 100,000" ])
                        , \_ -> lineEdit Locale.en "l1" "price" "  " |> Result.map (problemTexts Locale.en) |> Expect.equal (Ok [ "Required" ])
                        , \_ -> lineEdit Locale.nb "l1" "price" "" |> Result.map (problemTexts Locale.nb) |> Expect.equal (Ok [ "Må fylles ut" ])
                        ]
                        ()
            , test "an empty optional number writes Nothing" <|
                \_ ->
                    lineEdit Locale.en "l1" "qty" ""
                        |> Result.map (\state -> Grid.changes (lineAttributes Locale.en) state |> List.map (\c -> c.after.qty))
                        |> Expect.equal (Ok [ Nothing ])
            , test "the status line counts the cells that need attention, in both languages" <|
                \_ ->
                    Expect.all
                        [ \_ -> lineView Locale.en Grid.revertAll |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__status" ] |> Query.hasNot [ S.text "attention" ]
                        , \_ -> lineEdit Locale.en "l1" "price" "x" |> Result.map (lineHtml Locale.en >> Query.find [ S.class "klar-data-grid__status" ] >> Query.has [ S.text "1 cell needs attention" ]) |> Result.withDefault (Expect.fail "no edit")
                        , \_ -> lineEdit Locale.nb "l1" "price" "x" |> Result.map (lineHtml Locale.nb >> Query.find [ S.class "klar-data-grid__status" ] >> Query.has [ S.text "1 celle må rettes" ]) |> Result.withDefault (Expect.fail "no edit")
                        ]
                        ()
            ]
        , describe "virtual"
            [ test "10 000 rows: only the rows in view are drawn, the counts say all" <|
                \_ ->
                    Expect.all
                        [ \_ -> bigHtml start |> Query.findAll [ S.class "klar-data-grid__body" ] |> Query.first |> Query.findAll [ S.attribute (Attr.attribute "role" "row") ] |> Query.count (Expect.all [ Expect.atLeast 13, Expect.lessThan 40 ])
                        , \_ -> bigHtml start |> Query.find [ S.attribute (Attr.attribute "role" "grid") ] |> Query.has [ S.attribute (Attr.attribute "aria-rowcount" "10001") ]
                        ]
                        ()
            , test "Mod+End scrolls to the last row, which is then drawn with the stop" <|
                \_ ->
                    bigApply (bigCell "p1" "name") (keyDown "End" True) start
                        |> Result.map
                            (\state ->
                                Expect.all
                                    [ \_ -> focusedOf state |> Expect.equal (Just ( "p10000", "unit" ))
                                    , \_ -> bigHtml state |> hasStop (bigCell "p10000" "unit")
                                    ]
                                    ()
                            )
                        |> Result.withDefault (Expect.fail "no move")
            , test "PageDown moves a screenful of rows" <|
                \_ ->
                    bigApply (bigCell "p1" "name") (keyDown "PageDown" False) start
                        |> Result.map focusedOf
                        |> Expect.equal (Ok (Just ( "p13", "name" )))
            , test "the row of the focused cell stays drawn, with the Tab stop, when it is scrolled away" <|
                \_ ->
                    Ok start
                        |> Result.andThen (bigApply (bigCell "p1" "name") Event.focus)
                        |> Result.andThen (bigApply "prices-grid" (Event.custom "scroll" (Encode.object [ ( "target", Encode.object [ ( "scrollTop", Encode.float 36000 ) ] ) ])))
                        |> Result.map
                            (\state ->
                                Expect.all
                                    [ \_ -> bigHtml state |> hasStop (bigCell "p1" "name")
                                    , \_ -> bigHtml state |> Query.has [ S.id (bigCell "p1001" "name") ]
                                    , \_ -> bigHtml state |> Query.hasNot [ S.id (bigCell "p500" "name") ]
                                    ]
                                    ()
                            )
                        |> Result.withDefault (Expect.fail "no scroll")
            ]
        , describe "money, date and choice columns"
            [ test "money, dates and choices are shown in the language of settings" <|
                \_ ->
                    Expect.all
                        [ \_ -> orderHtml Locale.nb (Grid.init "orders") |> Query.find [ S.id (orderCell "o1" "total") ] |> Query.has [ S.text "234,50", S.class "klar-data-grid__cell--numeric" ]
                        , \_ -> orderHtml Locale.en (Grid.init "orders") |> Query.find [ S.id (orderCell "o1" "total") ] |> Query.has [ S.text "1,234.50" ]
                        , \_ -> orderHtml Locale.nb (Grid.init "orders") |> Query.find [ S.id (orderCell "o1" "due") ] |> Query.has [ S.text "20.10.2026" ]
                        , \_ -> orderHtml Locale.en (Grid.init "orders") |> Query.find [ S.id (orderCell "o1" "due") ] |> Query.has [ S.text "2026-10-20" ]
                        , \_ -> orderHtml Locale.en (Grid.init "orders") |> Query.find [ S.id (orderCell "o1" "status") ] |> Query.has [ S.text "Open" ]
                        ]
                        ()
            , test "range and whole check money columns by the amount, and are ignored by date and text columns" <|
                \_ ->
                    let
                        problemsOf locale value =
                            orderEdit locale "o1" "total" value
                                |> Result.map (\state -> Grid.problems (moneyRangeAttributes locale) state |> List.map .problem)
                    in
                    Expect.all
                        [ \_ -> problemsOf Locale.en "-5" |> Expect.equal (Ok [ "Must be between 0 and 1,000" ])
                        , \_ -> problemsOf Locale.en "1000.01" |> Expect.equal (Ok [ "Must be between 0 and 1,000" ])
                        , \_ -> problemsOf Locale.en "1000" |> Expect.equal (Ok [])
                        , \_ -> problemsOf Locale.en "12.5" |> Expect.equal (Ok [])
                        , \_ -> orderEdit Locale.en "o1" "due" "2026-11-01" |> Result.map (\state -> Grid.problems (moneyRangeAttributes Locale.en) state) |> Expect.equal (Ok [])
                        , \_ -> orderEdit Locale.en "o1" "total" "12.5" |> Result.map (\state -> Grid.problems (moneyWholeAttributes Locale.en) state |> List.map .problem) |> Expect.equal (Ok [ "Must be a whole amount" ])
                        , \_ -> orderEdit Locale.en "o1" "total" "12" |> Result.map (\state -> Grid.problems (moneyWholeAttributes Locale.en) state |> List.map .problem) |> Expect.equal (Ok [])
                        ]
                        ()
            , test "a typed amount is exact, in the column's currency" <|
                \_ ->
                    orderEdit Locale.nb "o1" "total" "1 000 000 000 000,01"
                        |> Result.map (\state -> Grid.changes (orderAttributes Locale.nb) state |> List.map (\c -> Maybe.map Money.toMinor c.after.total))
                        |> Expect.equal (Ok [ Just 100000000000001 ])
            , test "too many decimals and a word are problems in the money words" <|
                \_ ->
                    Expect.all
                        [ \_ -> orderEdit Locale.en "o1" "total" "1.005" |> Result.map (orderProblems Locale.en >> List.length) |> Expect.equal (Ok 1)
                        , \_ -> orderEdit Locale.en "o1" "total" "abc" |> Result.map (orderProblems Locale.en >> List.length) |> Expect.equal (Ok 1)
                        , \_ -> orderEdit Locale.en "o1" "total" "" |> Result.map (orderProblems Locale.en) |> Expect.equal (Ok [ "Required" ])
                        ]
                        ()
            , test "a typed date is read like the date picker reads it" <|
                \_ ->
                    Expect.all
                        [ \_ -> orderEdit Locale.nb "o1" "due" "1.11.2026" |> Result.map (orderDues Locale.nb) |> Expect.equal (Ok [ Date.fromParts 2026 11 1 ])
                        , \_ -> orderEdit Locale.en "o1" "due" "2026-12-24" |> Result.map (orderDues Locale.en) |> Expect.equal (Ok [ Date.fromParts 2026 12 24 ])
                        , \_ -> orderEdit Locale.en "o1" "due" "" |> Result.map (orderDues Locale.en) |> Expect.equal (Ok [ Nothing ])
                        , \_ -> orderEdit Locale.en "o1" "due" "soon" |> Result.map (orderProblems Locale.en >> List.length) |> Expect.equal (Ok 1)
                        ]
                        ()
            , test "a choice is one of the option labels, upper or lower case alike" <|
                \_ ->
                    Expect.all
                        [ \_ -> orderEdit Locale.en "o1" "status" " shipped " |> Result.map (orderStatuses Locale.en) |> Expect.equal (Ok [ Just Shipped ])
                        , \_ -> orderEdit Locale.nb "o1" "status" "Kanskje" |> Result.map (orderProblems Locale.nb) |> Expect.equal (Ok [ "Velg et av valgene" ])
                        , \_ -> orderEdit Locale.en "o1" "status" "Archived" |> Result.map (orderProblems Locale.en) |> Expect.equal (Ok [ "This option cannot be chosen" ])
                        , \_ -> orderEdit Locale.en "o1" "status" "" |> Result.map (orderStatuses Locale.en) |> Expect.equal (Ok [ Nothing ])
                        ]
                        ()
            , test "an amount of another currency is shown with its code, and an edit is read in the column's" <|
                \_ ->
                    Grid.view identity (orderAttributesWith [ { id = "o1", total = Money.fromMinor Money.eur 500, due = Nothing, status = Nothing } ] Locale.en) (Grid.init "orders")
                        |> Query.fromHtml
                        |> Query.find [ S.id (orderCell "o1" "total") ]
                        |> Query.has [ S.text "EUR" ]
            , test "a name two options share is refused, not picked" <|
                \_ ->
                    orderEdit Locale.en "o1" "status" "open"
                        |> Result.map (\state -> Grid.problems (twinAttributes Locale.en) state |> List.map .problem)
                        |> Expect.equal (Ok [ "Several options have this name" ])
            , test "the text box of a choice suggests the labels that can be chosen" <|
                \_ ->
                    orderApply Locale.en (orderCell "o1" "status") (keyDown "Enter" False) (Grid.init "orders")
                        |> Result.map
                            (\state ->
                                orderHtml Locale.en state
                                    |> Query.findAll [ S.tag "datalist", S.containing [ S.tag "option" ] ]
                                    |> Query.first
                                    |> Query.children [ S.tag "option" ]
                                    |> Query.count (Expect.equal 2)
                            )
                        |> Result.withDefault (Expect.fail "no edit")
            ]
        ]


bigProducts : List Product
bigProducts =
    List.map (\i -> { sku = "p" ++ String.fromInt i, name = "Product " ++ String.fromInt i, unit = "box" }) (List.range 1 10000)


bigHtml : Grid.State String -> Query.Single Grid.Msg
bigHtml state =
    Grid.view identity (Grid.virtual :: attributes bigProducts) state |> Query.fromHtml


bigCell : String -> String -> String
bigCell row column =
    Grid.cellId Ids.string start row (Grid.columnId column)


bigApply : String -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
bigApply domId event state =
    bigHtml state
        |> Query.find [ S.id domId ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


statusIds : Ids.Ids Status
statusIds =
    Ids.list
        (\status ->
            case status of
                Open ->
                    "open"

                Shipped ->
                    "shipped"

                Archived ->
                    "archived"
        )
        [ Open, Shipped, Archived ]


type Status
    = Open
    | Shipped
    | Archived


type alias Order =
    { id : String, total : Maybe Money.Money, due : Maybe Date.Date, status : Maybe Status }


orders : List Order
orders =
    [ { id = "o1", total = Money.fromMinor Money.nok 123450, due = Date.fromParts 2026 10 20, status = Just Open } ]


orderAttributes : Locale.Locale -> List (Grid.Attribute String Order Grid.Msg)
orderAttributes =
    orderAttributesWith orders


{-| The order grid with a second option named "Open" (in the status column).
-}
twinAttributes : Locale.Locale -> List (Grid.Attribute String Order Grid.Msg)
twinAttributes locale =
    orderAttributes locale
        ++ [ Grid.columns
                [ Grid.choice statusIds
                    (Grid.columnId "status")
                    { header = "Status"
                    , options = [ Select.option Open "Open", Select.option Shipped "open" ]
                    , get = .status
                    , set = \v o -> { o | status = v }
                    }
                ]
           ]


orderAttributesWith : List Order -> Locale.Locale -> List (Grid.Attribute String Order Grid.Msg)
orderAttributesWith list locale =
    [ Grid.settings (Settings.withLocale locale Settings.default)
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded list)
    , Grid.columns
        [ Grid.money Money.nok (Grid.columnId "total") { header = "Total", get = .total, set = \v o -> { o | total = v } } |> Grid.required
        , Grid.date (Grid.columnId "due") { header = "Due", get = .due, set = \v o -> { o | due = v } }
        , Grid.choice statusIds
            (Grid.columnId "status")
            { header = "Status"
            , options = [ Select.option Open "Open", Select.option Shipped "Shipped", Select.option Archived "Archived" |> Select.disabledOption ]
            , get = .status
            , set = \v o -> { o | status = v }
            }
        ]
    ]


{-| The money column with range 0 1000, and a date column that range and whole must ignore.
-}
moneyRangeAttributes : Locale.Locale -> List (Grid.Attribute String Order Grid.Msg)
moneyRangeAttributes locale =
    orderAttributes locale
        ++ [ Grid.columns
                [ Grid.money Money.nok (Grid.columnId "total") { header = "Total", get = .total, set = \v o -> { o | total = v } } |> Grid.range 0 1000
                , Grid.date (Grid.columnId "due") { header = "Due", get = .due, set = \v o -> { o | due = v } } |> Grid.range 0 1 |> Grid.whole
                ]
           ]


moneyWholeAttributes : Locale.Locale -> List (Grid.Attribute String Order Grid.Msg)
moneyWholeAttributes locale =
    orderAttributes locale
        ++ [ Grid.columns
                [ Grid.money Money.nok (Grid.columnId "total") { header = "Total", get = .total, set = \v o -> { o | total = v } } |> Grid.whole ]
           ]


orderHtml : Locale.Locale -> Grid.State String -> Query.Single Grid.Msg
orderHtml locale state =
    Grid.view identity (orderAttributes locale) state |> Query.fromHtml


orderCell : String -> String -> String
orderCell row column =
    Grid.cellId Ids.string (Grid.init "orders") row (Grid.columnId column)


orderApply : Locale.Locale -> String -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
orderApply locale domId event state =
    orderHtml locale state
        |> Query.find [ S.id domId ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


orderEdit : Locale.Locale -> String -> String -> String -> Result String (Grid.State String)
orderEdit locale row column value =
    let
        box =
            Grid.inputId Ids.string (Grid.init "orders") row (Grid.columnId column)
    in
    Ok (Grid.init "orders")
        |> Result.andThen (orderApply locale (orderCell row column) (keyDown "Enter" False))
        |> Result.andThen (orderApply locale box (Event.input value))
        |> Result.andThen (orderApply locale box (keyDown "Enter" False))


orderProblems : Locale.Locale -> Grid.State String -> List String
orderProblems locale state =
    Grid.problems (orderAttributes locale) state |> List.map .problem


orderDues : Locale.Locale -> Grid.State String -> List (Maybe Date.Date)
orderDues locale state =
    Grid.changes (orderAttributes locale) state |> List.map (\c -> c.after.due)


orderStatuses : Locale.Locale -> Grid.State String -> List (Maybe Status)
orderStatuses locale state =
    Grid.changes (orderAttributes locale) state |> List.map (\c -> c.after.status)


type alias Line =
    { id : String, price : Maybe Float, qty : Maybe Float }


lines : List Line
lines =
    [ { id = "l1", price = Just 1234.5, qty = Just 2 }, { id = "l2", price = Just 10, qty = Nothing } ]


lineAttributes : Locale.Locale -> List (Grid.Attribute String Line Grid.Msg)
lineAttributes locale =
    [ Grid.settings (Settings.withLocale locale Settings.default)
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded lines)
    , Grid.columns
        [ Grid.number (Grid.columnId "price") { header = "Price", get = .price, set = \v l -> { l | price = v } } |> Grid.required |> Grid.range 0 100000
        , Grid.number (Grid.columnId "qty") { header = "Quantity", get = .qty, set = \v l -> { l | qty = v } } |> Grid.whole
        ]
    ]


lineHtml : Locale.Locale -> Grid.State String -> Query.Single Grid.Msg
lineHtml locale state =
    Grid.view identity (lineAttributes locale) state |> Query.fromHtml


lineView : Locale.Locale -> (Grid.State String -> Grid.State String) -> Html Grid.Msg
lineView locale f =
    Grid.view identity (lineAttributes locale) (f (Grid.init "lines"))


lineCell : String -> String -> String
lineCell row column =
    Grid.cellId Ids.string (Grid.init "lines") row (Grid.columnId column)


{-| Start editing a line cell with Enter, type, and press Enter.
-}
lineEdit : Locale.Locale -> String -> String -> String -> Result String (Grid.State String)
lineEdit locale row column value =
    let
        apply domId event state =
            lineHtml locale state
                |> Query.find [ S.id domId ]
                |> Event.simulate event
                |> Event.toResult
                |> Result.map (\msg -> Tuple.first (Grid.update msg state))
    in
    Ok (Grid.init "lines")
        |> Result.andThen (apply (lineCell row column) (keyDown "Enter" False))
        |> Result.andThen (apply (Grid.inputId Ids.string (Grid.init "lines") row (Grid.columnId column)) (Event.input value))
        |> Result.andThen (apply (Grid.inputId Ids.string (Grid.init "lines") row (Grid.columnId column)) (keyDown "Enter" False))


problemTexts : Locale.Locale -> Grid.State String -> List String
problemTexts locale state =
    Grid.problems (lineAttributes locale) state |> List.map .problem


input : String -> String -> String
input row column =
    Grid.inputId Ids.string start row (Grid.columnId column)


on : String -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
on domId event state =
    view state
        |> Query.fromHtml
        |> Query.find [ S.id domId ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


typeIn : String -> String -> String -> Result String (Grid.State String)
typeIn row column value =
    press row column "Enter" False start
        |> Result.andThen (on (input row column) (Event.input value))


{-| Start editing a cell, type a value, then press a key in the text box.
-}
edit : String -> String -> String -> String -> Bool -> Result String (Grid.State String)
edit row column value key shift =
    typeIn row column value
        |> Result.andThen
            (on (input row column)
                (Event.custom "keydown"
                    (Encode.object
                        [ ( "key", Encode.string key )
                        , ( "ctrlKey", Encode.bool False )
                        , ( "metaKey", Encode.bool False )
                        , ( "shiftKey", Encode.bool shift )
                        , ( "altKey", Encode.bool False )
                        ]
                    )
                )
            )


typedNames : Grid.State String -> List ( String, String )
typedNames state =
    Grid.changes (attributes products) state |> List.map (\c -> ( c.id, c.after.name ))


mod : String -> String -> String -> Grid.State String -> Result String (Grid.State String)
mod row column key =
    pressWith { shift = False, mod = True } row column key


typedAndCommitted : String -> String -> Result String (Grid.State String)
typedAndCommitted row value =
    typeIn row "name" value
        |> Result.andThen (on (input row "name") (keyDown "Enter" False))


andThenEdit : String -> String -> Grid.State String -> Result String (Grid.State String)
andThenEdit row value state =
    press row "name" "Enter" False state
        |> Result.andThen (on (input row "name") (Event.input value))
        |> Result.andThen (on (input row "name") (keyDown "Enter" False))


undoSuite : Test
undoSuite =
    describe "undo"
        [ test "type, undo, redo" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.andThen (mod "p2" "name" "z")
                    |> Result.andThen
                        (\undone ->
                            mod "p2" "name" "y" undone
                                |> Result.map (\redone -> ( typedNames undone, typedNames redone ))
                        )
                    |> Expect.equal (Ok ( [], [ ( "p2", "x" ) ] ))
        , test "Mod+Shift+Z redoes too" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.andThen (mod "p2" "name" "z")
                    |> Result.andThen (pressWith { shift = True, mod = True } "p2" "name" "Z")
                    |> Result.map typedNames
                    |> Expect.equal (Ok [ ( "p2", "x" ) ])
        , test "undo takes the focus to the cell that changed" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.andThen (press "p5" "unit" "ArrowDown" False)
                    |> Result.andThen (mod "p6" "unit" "z")
                    |> Result.map (Grid.focusedCell Ids.string)
                    |> Expect.equal (Ok (Just { row = "p2", column = Grid.columnId "name" }))
        , test "two edits are two steps" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.andThen (andThenEdit "p3" "y")
                    |> Result.andThen (mod "p3" "name" "z")
                    |> Result.map (\state -> ( typedNames state, Grid.canUndo state ))
                    |> Expect.equal (Ok ( [ ( "p2", "x" ) ], True ))
        , test "an edit started in another cell while one is open ends the open one as a step" <|
            \_ ->
                -- the open edit's text box went away without a blur (its row was taken out)
                typeIn "p2" "name" "x"
                    |> Result.andThen (on (cell "p3" "name") (Event.custom "dblclick" (Encode.object [])))
                    |> Result.andThen
                        (\editingP3 ->
                            -- the undo history is offered once no cell is being edited
                            on (input "p3" "name")
                                (Event.custom "keydown"
                                    (Encode.object
                                        [ ( "key", Encode.string "Escape" )
                                        , ( "ctrlKey", Encode.bool False )
                                        , ( "metaKey", Encode.bool False )
                                        , ( "shiftKey", Encode.bool False )
                                        , ( "altKey", Encode.bool False )
                                        ]
                                    )
                                )
                                editingP3
                                |> Result.map (\done -> ( ( typedNames editingP3, Grid.editing Ids.string editingP3 ), Grid.canUndo done ))
                        )
                    |> Expect.equal (Ok ( ( [ ( "p2", "x" ) ], Just { row = "p3", column = Grid.columnId "name" } ), True ))
        , test "an open edit with the cell's own text, ended by an edit in another cell, leaves nothing typed" <|
            \_ ->
                typeIn "p2" "name" "Product 2"
                    |> Result.andThen (on (cell "p3" "name") (Event.custom "dblclick" (Encode.object [])))
                    |> Result.map (\state -> ( typedNames state, Grid.canUndo state ))
                    |> Expect.equal (Ok ( [], False ))
        , test "Escape records no step" <|
            \_ ->
                edit "p2" "name" "x" "Escape" False
                    |> Result.map (\state -> ( Grid.canUndo state, typedNames state ))
                    |> Expect.equal (Ok ( False, [] ))
        , test "an edit that ends with the text it began with records no step" <|
            \_ ->
                typedAndCommitted "p2" "Product 2"
                    |> Result.map Grid.canUndo
                    |> Expect.equal (Ok False)
        , test "Delete to clear is one step" <|
            \_ ->
                press "p2" "name" "Delete" False start
                    |> Result.andThen (mod "p2" "name" "z")
                    |> Result.map (\state -> ( typedNames state, Grid.canUndo state, Grid.canRedo state ))
                    |> Expect.equal (Ok ( [], False, True ))
        , test "undo after revertRow brings the typed text back" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.map (Grid.revertRow Ids.string "p2")
                    |> Result.andThen
                        (\reverted ->
                            mod "p2" "name" "z" reverted
                                |> Result.map (\undone -> ( typedNames reverted, typedNames undone ))
                        )
                    |> Expect.equal (Ok ( [], [ ( "p2", "x" ) ] ))
        , test "revertAll and accept forget the history" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.map
                        (\state ->
                            ( Grid.canUndo (Grid.revertAll state)
                            , Grid.canUndo
                                (Grid.accept
                                    (attributes
                                        (List.map
                                            (\p ->
                                                if p.sku == "p2" then
                                                    { p | name = "x" }

                                                else
                                                    p
                                            )
                                            products
                                        )
                                    )
                                    state
                                )
                            )
                        )
                    |> Expect.equal (Ok ( False, False ))
        , test "a new step forgets what could be redone" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.andThen (mod "p2" "name" "z")
                    |> Result.andThen (andThenEdit "p3" "y")
                    |> Result.map (\state -> ( Grid.canRedo state, typedNames state ))
                    |> Expect.equal (Ok ( False, [ ( "p3", "y" ) ] ))
        , test "canUndo and canRedo, and the functions" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.map
                        (\state ->
                            let
                                undone =
                                    Grid.undo state
                            in
                            [ Grid.canUndo state, Grid.canRedo state, Grid.canUndo undone, Grid.canRedo undone, Grid.canUndo (Grid.redo undone), typedNames (Grid.undo (Grid.init "x")) == [] ]
                        )
                    |> Expect.equal (Ok [ True, False, False, True, True, True ])
        , test "Mod+Z in the text box of a cell being edited is not taken" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.andThen (press "p3" "name" "Enter" False)
                    |> Result.andThen
                        (\state ->
                            view state
                                |> Query.fromHtml
                                |> Query.find [ S.id (input "p3" "name") ]
                                |> Event.simulate (keyDown "z" True)
                                |> Event.toResult
                                |> Result.map (always ())
                                |> (\r -> Ok (Result.toMaybe r == Nothing))
                        )
                    |> Expect.equal (Ok True)
        , test "the status line says what was undone" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.andThen (mod "p2" "name" "z")
                    |> Result.map (\state -> view state |> Query.fromHtml |> Query.has [ S.text "Undone: Product of p2" ])
                    |> Result.withDefault (Expect.fail "no state")
        , test "in a virtual grid undo scrolls to the undone row and focuses its cell" <|
            \_ ->
                bigApply (bigCell "p1" "name") (keyDown "Delete" False) start
                    |> Result.andThen (bigApply (bigCell "p1" "name") (keyDown "End" True))
                    |> Result.andThen (bigApply (bigCell "p10000" "unit") (keyDown "z" True))
                    |> Result.map
                        (\state ->
                            Expect.all
                                [ \_ -> focusedOf state |> Expect.equal (Just ( "p1", "name" ))
                                , \_ -> bigHtml state |> Query.has [ S.id (bigCell "p1" "name") ]
                                , \_ -> bigHtml state |> Query.hasNot [ S.id (bigCell "p9000" "name") ]
                                ]
                                ()
                        )
                    |> Result.withDefault (Expect.fail "no undo")
        , test "a step whose row is gone is dropped, and the next one is undone" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.andThen (andThenEdit "p3" "y")
                    |> Result.andThen (pressOn (List.filter (\p -> p.sku /= "p3") products) { shift = False, mod = True } "p5" "name" "z")
                    |> Result.map (\state -> ( focusedOf state, Grid.canUndo state, Grid.canRedo state ))
                    |> Expect.equal (Ok ( Just ( "p2", "name" ), False, True ))
        , test "Mod+Z with nothing to undo is still the grid's (the browser does not get it)" <|
            \_ ->
                press "p2" "name" "z" True start
                    |> Result.map Grid.canUndo
                    |> Expect.equal (Ok False)
        , test "the status line names the row by its first column and says it is undone" <|
            \_ ->
                zaEdit "p2" "a" "x" start
                    |> Result.andThen (applyWith (namedAttributes zaColumns) (cell "p2" "a") (keyDown "z" True))
                    |> Result.map (\state -> Grid.view identity (namedAttributes zaColumns) state |> Query.fromHtml |> Query.has [ S.text "Undone: A of Product 2." ])
                    |> Result.withDefault (Expect.fail "no undo")
        , test "moving clears the announcement" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.andThen (mod "p2" "name" "z")
                    |> Result.andThen (press "p2" "name" "ArrowDown" False)
                    |> Result.map (\state -> view state |> Query.fromHtml |> Query.hasNot [ S.text "Undone" ])
                    |> Result.withDefault (Expect.fail "no move")
        , test "the same announcement twice differs by a no-break space" <|
            \_ ->
                typedAndCommitted "p2" "x"
                    |> Result.andThen (andThenEdit "p2" "y")
                    |> Result.andThen (mod "p2" "name" "z")
                    |> Result.andThen
                        (\first ->
                            mod "p2" "name" "z" first
                                |> Result.map
                                    (\second ->
                                        Expect.all
                                            [ \_ -> view first |> Query.fromHtml |> Query.has [ S.text "Undone: Product of p2.\u{00A0}" ]
                                            , \_ -> view second |> Query.fromHtml |> Query.has [ S.text "Undone: Product of p2. " ]
                                            ]
                                            ()
                                    )
                        )
                    |> Result.withDefault (Expect.fail "no undo")
        , test "undoing revertRow says so and focuses the first changed column in the grid's order" <|
            \_ ->
                Ok start
                    |> Result.andThen (zaEdit "p2" "a" "1")
                    |> Result.andThen (zaEdit "p2" "z" "2")
                    |> Result.map (Grid.revertRow Ids.string "p2")
                    |> Result.andThen (applyWith (namedAttributes zaColumns) (cell "p5" "z") (keyDown "z" True))
                    |> Result.map
                        (\state ->
                            Expect.all
                                [ \_ -> focusedOf state |> Expect.equal (Just ( "p2", "z" ))
                                , \_ -> Grid.view identity (namedAttributes zaColumns) state |> Query.fromHtml |> Query.has [ S.text "Undone: revert of Product 2." ]
                                ]
                                ()
                        )
                    |> Result.withDefault (Expect.fail "no undo")
        , test "the announcement is in Norwegian" <|
            \_ ->
                let
                    attrs =
                        Grid.settings (Settings.withLocale Locale.nb Settings.default) :: namedAttributes zaColumns
                in
                zaEdit "p2" "a" "x" start
                    |> Result.andThen (applyWith attrs (cell "p2" "a") (keyDown "z" True))
                    |> Result.map (\state -> Grid.view identity attrs state |> Query.fromHtml |> Query.has [ S.text "Angret: A i Product 2." ])
                    |> Result.withDefault (Expect.fail "no undo")
        ]


zaColumns : List (Grid.Column Product)
zaColumns =
    [ Grid.text (Grid.columnId "z") { header = "Z", get = .name, set = \v p -> { p | name = v } }
    , Grid.text (Grid.columnId "a") { header = "A", get = .unit, set = \v p -> { p | unit = v } }
    ]


namedAttributes : List (Grid.Column Product) -> List (Grid.Attribute String Product Grid.Msg)
namedAttributes columns =
    [ Grid.ariaLabel "Price list"
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded products)
    , Grid.columns columns
    ]


applyWith : List (Grid.Attribute String Product Grid.Msg) -> String -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
applyWith attrs domId event state =
    Grid.view identity attrs state
        |> Query.fromHtml
        |> Query.find [ S.id domId ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


zaEdit : String -> String -> String -> Grid.State String -> Result String (Grid.State String)
zaEdit row column value state =
    applyWith (namedAttributes zaColumns) (cell row column) (keyDown "Enter" False) state
        |> Result.andThen (applyWith (namedAttributes zaColumns) (input row column) (Event.input value))
        |> Result.andThen (applyWith (namedAttributes zaColumns) (input row column) (keyDown "Enter" False))



-- CLIPBOARD


{-| Send an event to the clipboard box (the hidden text box in the focused cell) and apply
the message.
-}
onClipboard : List (Grid.Attribute String Product Grid.Msg) -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
onClipboard attrs event state =
    Grid.view identity attrs state
        |> Query.fromHtml
        |> Query.find [ S.class "klar-data-grid__clipboard" ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


{-| The `input` event the browser sends after a paste into the box: the box then holds
the pasted text (all of the box's text was selected, so the paste replaced it).
-}
pasteEvent : String -> ( String, Encode.Value )
pasteEvent text =
    Event.custom "input"
        (Encode.object
            [ ( "inputType", Encode.string "insertFromPaste" )
            , ( "target", Encode.object [ ( "value", Encode.string text ) ] )
            ]
        )


paste : String -> Grid.State String -> Result String (Grid.State String)
paste text =
    onClipboard (attributes products) (pasteEvent text)


focusedAt : String -> String -> Result String (Grid.State String)
focusedAt row column =
    focusOn row column start


{-| A range of four cells, Product and Unit of p1 and p2, with the focus on p2's unit.
-}
inRange : Result String (Grid.State String)
inRange =
    focusedAt "p1" "name"
        |> Result.andThen (shiftPress "p1" "name" "ArrowDown")
        |> Result.andThen (shiftPress "p2" "name" "ArrowRight")


{-| An `input` event of the clipboard box that is not a paste.
-}
inputEvent : String -> String -> ( String, Encode.Value )
inputEvent kind data =
    Event.custom "input"
        (Encode.object
            [ ( "inputType", Encode.string kind )
            , ( "data", Encode.string data )
            , ( "isComposing", Encode.bool False )
            , ( "target", Encode.object [ ( "value", Encode.string data ) ] )
            ]
        )


editingOf : Grid.State String -> Maybe ( String, String )
editingOf state =
    Grid.editing Ids.string state |> Maybe.map (\e -> ( e.row, Grid.columnName e.column ))


altKey : String -> ( String, Encode.Value )
altKey key =
    Event.custom "keydown" (Encode.object [ ( "key", Encode.string key ), ( "ctrlKey", Encode.bool False ), ( "metaKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "altKey", Encode.bool True ) ])


{-| The rows that changed, with their name and unit.
-}
changedRows : Grid.State String -> List ( String, String, String )
changedRows state =
    Grid.changes (attributes products) state |> List.map (\c -> ( c.id, c.after.name, c.after.unit ))


says : String -> Result String (Grid.State String) -> Expect.Expectation
says words result =
    case result of
        Ok state ->
            view state |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__status" ] |> Query.has [ S.text words ]

        Err problem ->
            Expect.fail problem


clipboardSuite : Test
clipboardSuite =
    describe "clipboard"
        [ test "the clipboard box is in the focused cell, named by its column" <|
            \_ ->
                focusedAt "p2" "name"
                    |> Result.map
                        (\state ->
                            view state
                                |> Query.fromHtml
                                |> Query.find [ S.id (cell "p2" "name") ]
                                |> Query.find [ S.class "klar-data-grid__clipboard" ]
                                |> Query.has [ S.attribute (Attr.attribute "aria-label" "Product"), S.attribute (Attr.value "Product 2") ]
                        )
                    |> Result.withDefault (Expect.fail "no focus")
        , test "a focused read-only cell has a clipboard box too, said to be read-only" <|
            \_ ->
                view start
                    |> Query.fromHtml
                    |> Query.find [ S.class "klar-data-grid__clipboard" ]
                    |> Query.has [ S.attribute (Attr.attribute "aria-readonly" "true"), S.attribute (Attr.value "p1") ]
        , test "a cell being edited keeps the clipboard box after the text box, whose focus hides it (the stylesheet)" <|
            \_ ->
                press "p2" "name" "Enter" False start
                    |> Result.map (\state -> view state |> Query.fromHtml |> Query.findAll [ S.class "klar-data-grid__clipboard" ] |> Query.count (Expect.equal 1))
                    |> Result.withDefault (Expect.fail "no edit")
        , test "with a range the box holds the focused cell's text and is named with the number of cells" <|
            \_ ->
                inRange
                    |> Result.map
                        (\state ->
                            view state
                                |> Query.fromHtml
                                |> Query.find [ S.id (cell "p2" "unit") ]
                                |> Query.find [ S.class "klar-data-grid__clipboard" ]
                                |> Query.has [ S.attribute (Attr.value "box"), S.attribute (Attr.attribute "aria-label" "Unit, 4 cells selected") ]
                        )
                    |> Result.withDefault (Expect.fail "no range")
        , test "the name says the number of cells in Norwegian" <|
            \_ ->
                inRange
                    |> Result.map
                        (\state ->
                            Grid.view identity (Grid.settings (Settings.withLocale Locale.nb Settings.default) :: attributes products) state
                                |> Query.fromHtml
                                |> Query.find [ S.class "klar-data-grid__clipboard" ]
                                |> Query.has [ S.attribute (Attr.attribute "aria-label" "Unit, 4 celler valgt") ]
                        )
                    |> Result.withDefault (Expect.fail "no range")
        , test "a copy key on a range puts the range in the box as tab-separated text, drawn at once" <|
            \_ ->
                let
                    copyKey =
                        Event.custom "keydown" (Encode.object [ ( "key", Encode.string "c" ), ( "ctrlKey", Encode.bool True ), ( "metaKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "altKey", Encode.bool False ) ])
                in
                inRange
                    |> Result.map
                        (\state ->
                            Expect.all
                                [ \_ ->
                                    -- propagation stopped: virtual-dom draws the view before the browser copies
                                    view state |> Query.fromHtml |> Query.find [ S.id (cell "p2" "unit") ] |> Event.simulate copyKey |> Event.expectStopPropagation
                                , \_ ->
                                    view state |> Query.fromHtml |> Query.find [ S.id (cell "p2" "unit") ] |> Event.simulate copyKey |> Event.expectNotPreventDefault
                                , \_ ->
                                    mod "p2" "unit" "c" state
                                        |> Result.map (\copying -> view copying |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__clipboard" ] |> Query.has [ S.attribute (Attr.value "Product 1\tbox\nProduct 2\tbox") ])
                                        |> Result.withDefault (Expect.fail "no copy key")
                                , \_ ->
                                    -- the copy that follows takes the range out of the box again
                                    mod "p2" "unit" "c" state
                                        |> Result.andThen (onClipboard (attributes products) (Event.custom "copy" (Encode.object [])))
                                        |> Result.map (\copied -> view copied |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__clipboard" ] |> Query.has [ S.attribute (Attr.value "box") ])
                                        |> Result.withDefault (Expect.fail "no copy")
                                , \_ ->
                                    -- the Edit menu: beforecopy does the same
                                    onClipboard (attributes products) (Event.custom "beforecopy" (Encode.object [])) state
                                        |> Result.map (\copying -> view copying |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__clipboard" ] |> Query.has [ S.attribute (Attr.value "Product 1\tbox\nProduct 2\tbox") ])
                                        |> Result.withDefault (Expect.fail "no beforecopy")
                                ]
                                ()
                        )
                    |> Result.withDefault (Expect.fail "no range")
        , test "without a range beforecopy sends nothing (the box already holds the cell)" <|
            \_ ->
                focusedAt "p2" "name"
                    |> Result.andThen (onClipboard (attributes products) (Event.custom "beforecopy" (Encode.object [])))
                    |> Result.map (always ())
                    |> Expect.err
        , test "a range of more than 100000 cells is not copied, and the status line says so" <|
            \_ ->
                let
                    huge =
                        Grid.virtual :: attributes (List.map (\i -> { sku = "p" ++ String.fromInt i, name = "n", unit = "u" }) (List.range 1 34000))

                    copyEvent =
                        Event.custom "copy" (Encode.object [])

                    selectedAll =
                        Grid.view identity huge start
                            |> Query.fromHtml
                            |> Query.find [ S.id (cell "p1" "name") ]
                            |> Event.simulate (Event.custom "keydown" (Encode.object [ ( "key", Encode.string "a" ), ( "ctrlKey", Encode.bool True ), ( "metaKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "altKey", Encode.bool False ) ]))
                            |> Event.toResult
                            |> Result.map (\msg -> Tuple.first (Grid.update msg start))
                in
                selectedAll
                    |> Result.map
                        (\state ->
                            Expect.all
                                [ \_ -> Grid.view identity huge state |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__clipboard" ] |> Event.simulate copyEvent |> Event.expectPreventDefault
                                , \_ ->
                                    onClipboard huge copyEvent state
                                        |> Result.map (\refused -> Grid.view identity huge refused |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__status" ] |> Query.has [ S.text "Nothing copied: 102000 cells are more than the limit of 100000." ])
                                        |> Result.withDefault (Expect.fail "no copy")
                                ]
                                ()
                        )
                    |> Result.withDefault (Expect.fail "no range")
        , test "the box holds typed text as it is shown" <|
            \_ ->
                typedAndCommitted "p2" "Crate"
                    |> Result.andThen (press "p3" "name" "ArrowUp" False)
                    |> Result.map (\state -> view state |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__clipboard" ] |> Query.has [ S.attribute (Attr.value "Crate") ])
                    |> Result.withDefault (Expect.fail "no edit")
        , test "a paste writes a block of cells from the focused cell, to the right and down" <|
            \_ ->
                focusedAt "p2" "name"
                    |> Result.andThen (paste "Crate\tkg\u{000D}\nPallet\tl\u{000D}\n")
                    |> Result.map changedRows
                    |> Expect.equal (Ok [ ( "p2", "Crate", "kg" ), ( "p3", "Pallet", "l" ) ])
        , test "a paste starts at the top left cell of a range" <|
            \_ ->
                focusedAt "p3" "unit"
                    |> Result.andThen (shiftPress "p3" "unit" "ArrowUp")
                    |> Result.andThen (shiftPress "p2" "unit" "ArrowLeft")
                    |> Result.andThen (paste "A\tB")
                    |> Result.map changedRows
                    |> Expect.equal (Ok [ ( "p2", "A", "B" ) ])
        , test "one value pasted on a range fills the range" <|
            \_ ->
                focusedAt "p1" "name"
                    |> Result.andThen (shiftPress "p1" "name" "ArrowDown")
                    |> Result.andThen (shiftPress "p2" "name" "ArrowRight")
                    |> Result.andThen (paste "x\n")
                    |> Result.map changedRows
                    |> Expect.equal (Ok [ ( "p1", "x", "x" ), ( "p2", "x", "x" ) ])
        , test "read-only cells and cells beyond the grid are skipped, not shifted, and counted" <|
            \_ ->
                let
                    pasted =
                        focusedAt "p24" "sku"
                            |> Result.andThen (paste "a\tb\tc\td\na2\tb2\tc2\td2\na3\tb3\tc3\td3")
                in
                Expect.all
                    [ \_ -> pasted |> Result.map changedRows |> Expect.equal (Ok [ ( "p24", "b", "c" ), ( "p25", "b2", "c2" ) ])
                    , \_ -> pasted |> says "Pasted 4 of 12 cells."
                    ]
                    ()
        , test "a whole paste says how many cells" <|
            \_ ->
                focusedAt "p2" "name" |> Result.andThen (paste "a\tb") |> says "Pasted 2 cells."
        , test "a pasted value is checked like a typed one, and kept as pasted" <|
            \_ ->
                let
                    apply domId event state =
                        lineHtml Locale.en state
                            |> Query.find [ S.id domId ]
                            |> Event.simulate event
                            |> Event.toResult
                            |> Result.map (\msg -> Tuple.first (Grid.update msg state))
                in
                Ok (Grid.init "lines")
                    |> Result.andThen (apply (lineCell "l1" "price") Event.focus)
                    |> Result.andThen
                        (\state ->
                            lineHtml Locale.en state
                                |> Query.find [ S.class "klar-data-grid__clipboard" ]
                                |> Event.simulate (pasteEvent "abc\t2.5")
                                |> Event.toResult
                                |> Result.map (\msg -> Tuple.first (Grid.update msg state))
                        )
                    |> Result.map
                        (\state ->
                            ( Grid.problems (lineAttributes Locale.en) state |> List.map (\p -> ( p.id, Grid.columnName p.column, p.typed ))
                            , Grid.canSave (lineAttributes Locale.en) state
                            , problemTexts Locale.en state |> List.drop 1
                            )
                        )
                    |> Expect.equal (Ok ( [ ( "l1", "price", "abc" ), ( "l1", "qty", "2.5" ) ], False, [ "Must be a whole number" ] ))
        , test "a pasted text equal to the row's own leaves nothing typed and no step" <|
            \_ ->
                focusedAt "p2" "name"
                    |> Result.andThen (paste "Product 2\u{000D}\n")
                    |> Result.map (\state -> ( changedRows state, Grid.canUndo state ))
                    |> Expect.equal (Ok ( [], False ))
        , test "a paste is one undo step, and its undo is announced" <|
            \_ ->
                let
                    undone =
                        focusedAt "p2" "name"
                            |> Result.andThen (paste "a\tb\nc\td")
                            |> Result.andThen (mod "p2" "name" "z")
                in
                Expect.all
                    [ \_ -> undone |> Result.map (\state -> ( changedRows state, Grid.canUndo state, Grid.canRedo state )) |> Expect.equal (Ok ( [], False, True ))
                    , \_ -> undone |> says "Undone: paste of 4 cells."
                    , \_ -> undone |> Result.andThen (mod "p2" "name" "y") |> Result.map changedRows |> Expect.equal (Ok [ ( "p2", "a", "b" ), ( "p3", "c", "d" ) ])
                    ]
                    ()
        , test "an input that is neither a paste nor text is put back, not written" <|
            \_ ->
                focusedAt "p2" "name"
                    |> Result.andThen (onClipboard (attributes products) (inputEvent "deleteContentBackward" ""))
                    |> Result.map (\state -> ( changedRows state, Grid.canUndo state, editingOf state ))
                    |> Expect.equal (Ok ( [], False, Nothing ))
        , test "the input events of a composition are left alone (putting the box back would break it)" <|
            \_ ->
                Expect.all
                    [ \_ -> focusedAt "p2" "name" |> Result.andThen (onClipboard (attributes products) (inputEvent "insertCompositionText" "´")) |> Result.map (always ()) |> Expect.err
                    , \_ ->
                        focusedAt "p2" "name"
                            |> Result.andThen
                                (onClipboard (attributes products)
                                    (Event.custom "input" (Encode.object [ ( "inputType", Encode.string "insertText" ), ( "data", Encode.string "k" ), ( "isComposing", Encode.bool True ) ]))
                                )
                            |> Result.map (always ())
                            |> Expect.err
                    ]
                    ()
        , test "a finished composition (a dead key, an input method) starts editing with its text" <|
            \_ ->
                focusedAt "p2" "name"
                    |> Result.andThen (onClipboard (attributes products) (Event.custom "compositionend" (Encode.object [ ( "data", Encode.string "é" ) ])))
                    |> Result.map (\state -> ( editingOf state, view state |> Query.fromHtml |> Query.findAll [ S.id (input "p2" "name"), S.attribute (Attr.value "é") ] |> Query.count (Expect.equal 1) ))
                    |> Result.map (\( editing, hasText ) -> Expect.all [ \_ -> editing |> Expect.equal (Just ( "p2", "name" )), \_ -> hasText ] ())
                    |> Result.withDefault (Expect.fail "no composition")
        , test "text inserted without a key the grid saw (Option+key, Unidentified) starts editing with it" <|
            \_ ->
                focusedAt "p2" "name"
                    |> Result.andThen (onClipboard (attributes products) (inputEvent "insertText" "ø"))
                    |> Result.map (\state -> ( editingOf state, view state |> Query.fromHtml |> Query.findAll [ S.id (input "p2" "name"), S.attribute (Attr.value "ø") ] |> Query.count (Expect.equal 1) ))
                    |> Result.map (\( editing, hasText ) -> Expect.all [ \_ -> editing |> Expect.equal (Just ( "p2", "name" )), \_ -> hasText ] ())
                    |> Result.withDefault (Expect.fail "no text")
        , test "text inserted on a read-only cell is put back" <|
            \_ ->
                Expect.all
                    [ \_ -> focusedAt "p2" "sku" |> Result.andThen (onClipboard (attributes products) (inputEvent "insertText" "x")) |> Result.map (\state -> ( editingOf state, changedRows state )) |> Expect.equal (Ok ( Nothing, [] ))
                    , \_ -> focusedAt "p2" "sku" |> Result.andThen (onClipboard (attributes products) (Event.custom "compositionend" (Encode.object [ ( "data", Encode.string "é" ) ]))) |> Result.map (\state -> ( editingOf state, changedRows state )) |> Expect.equal (Ok ( Nothing, [] ))
                    ]
                    ()
        , test "keys with Alt alone are left to the browser (Alt+ArrowLeft goes back)" <|
            \_ ->
                let
                    altOn row column key =
                        view start |> Query.fromHtml |> Query.find [ S.id (cell row column) ] |> Event.simulate (altKey key) |> Event.toResult |> Result.map (always ())
                in
                Expect.all
                    [ \_ -> altOn "p2" "name" "ArrowLeft" |> Expect.err
                    , \_ -> altOn "p2" "name" "ArrowRight" |> Expect.err
                    , \_ -> altOn "p2" "sku" "ArrowLeft" |> Expect.err
                    , \_ -> altOn "p2" "sku" "d" |> Expect.err
                    , \_ -> altOn "p2" "name" "d" |> Expect.err
                    ]
                    ()
        , test "when nothing could change, the status line says the cells are read-only" <|
            \_ ->
                let
                    skuRange =
                        focusedAt "p1" "sku" |> Result.andThen (shiftPress "p1" "sku" "ArrowDown")
                in
                Expect.all
                    [ \_ -> focusedAt "p2" "sku" |> Result.andThen (paste "x") |> says "Nothing changed: the cell is read-only."
                    , \_ -> skuRange |> Result.andThen (paste "x\ny") |> says "Nothing changed: the cells are read-only."
                    , \_ -> skuRange |> Result.andThen (press "p2" "sku" "Delete" False) |> says "Nothing changed: the cells are read-only."
                    , \_ -> skuRange |> Result.andThen (onClipboard (attributes products) (Event.custom "cut" (Encode.object []))) |> says "Copied 2 cells. Nothing changed: the cells are read-only."
                    , \_ ->
                        focusedAt "p2" "sku"
                            |> Result.andThen (onClipboard (Grid.settings (Settings.withLocale Locale.nb Settings.default) :: attributes products) (pasteEvent "x"))
                            |> Result.map (\state -> Grid.view identity (Grid.settings (Settings.withLocale Locale.nb Settings.default) :: attributes products) state |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__status" ] |> Query.has [ S.text "Ingenting ble endret: cellen er skrivebeskyttet." ])
                            |> Result.withDefault (Expect.fail "no paste")
                    ]
                    ()
        , test "a pasted cell with line breaks (quoted by a spreadsheet) becomes one line" <|
            \_ ->
                focusedAt "p2" "name"
                    |> Result.andThen (paste "\"Crate\nlarge\"\t\"k\u{000D}\ng\"\n")
                    |> Result.map changedRows
                    |> Expect.equal (Ok [ ( "p2", "Crate large", "k g" ) ])
        , test "the focused cell's text, changed mark and problem are read once, from the clipboard box" <|
            \_ ->
                let
                    apply domId event state =
                        lineHtml Locale.en state
                            |> Query.find [ S.id domId ]
                            |> Event.simulate event
                            |> Event.toResult
                            |> Result.map (\msg -> Tuple.first (Grid.update msg state))

                    problemId =
                        lineCell "l1" "price" ++ "_-_problem"
                in
                lineEdit Locale.en "l1" "price" "abc"
                    |> Result.andThen (apply (lineCell "l1" "price") Event.focus)
                    |> Result.map
                        (\state ->
                            let
                                html =
                                    lineHtml Locale.en state |> Query.find [ S.id (lineCell "l1" "price") ]
                            in
                            Expect.all
                                [ \_ -> lineHtml Locale.en state |> Query.findAll [ S.attribute (Attr.attribute "aria-invalid" "true") ] |> Query.each (Query.has [ S.class "klar-data-grid__clipboard" ])
                                , \_ -> lineHtml Locale.en state |> Query.findAll [ S.attribute (Attr.attribute "aria-invalid" "true") ] |> Query.count (Expect.equal 1)
                                , \_ -> html |> Query.find [ S.class "klar-data-grid__clipboard" ] |> Query.has [ S.attribute (Attr.attribute "aria-describedby" (lineCell "l1" "price" ++ "_-_changed " ++ problemId)) ]
                                , \_ -> html |> Query.find [ S.class "klar-data-grid__clipboard" ] |> Query.has [ S.attribute (Attr.attribute "aria-invalid" "true"), S.attribute (Attr.value "abc") ]
                                , \_ -> html |> Query.find [ S.class "klar-sr-only" ] |> Query.has [ S.attribute (Attr.attribute "aria-hidden" "true") ]
                                , \_ -> html |> Query.findAll [ S.tag "span", S.attribute (Attr.attribute "aria-hidden" "true"), S.containing [ S.text "abc" ] ] |> Query.count (Expect.atLeast 1)
                                ]
                                ()
                        )
                    |> Result.withDefault (Expect.fail "no edit")
        , test "an empty paste writes nothing" <|
            \_ ->
                focusedAt "p2" "name"
                    |> Result.andThen (paste "")
                    |> Result.map (\state -> ( changedRows state, Grid.canUndo state ))
                    |> Expect.equal (Ok ( [], False ))
        , test "copy says how many cells were copied" <|
            \_ ->
                focusedAt "p1" "name"
                    |> Result.andThen (shiftPress "p1" "name" "ArrowDown")
                    |> Result.andThen (shiftPress "p2" "name" "ArrowRight")
                    |> Result.andThen (onClipboard (attributes products) (Event.custom "copy" (Encode.object [])))
                    |> says "Copied 4 cells."
        , test "cut empties the editable cells of the range as one step" <|
            \_ ->
                let
                    cut =
                        focusedAt "p1" "sku"
                            |> Result.andThen (shiftPress "p1" "sku" "ArrowRight")
                            |> Result.andThen (shiftPress "p1" "name" "ArrowDown")
                            |> Result.andThen (onClipboard (attributes products) (Event.custom "cut" (Encode.object [])))
                in
                Expect.all
                    [ \_ -> cut |> Result.map changedRows |> Expect.equal (Ok [ ( "p1", "", "box" ), ( "p2", "", "box" ) ])
                    , \_ -> cut |> says "Copied 4 cells, emptied 2."
                    , \_ -> cut |> Result.andThen (mod "p2" "name" "z") |> Result.map changedRows |> Expect.equal (Ok [])
                    ]
                    ()
        , test "cut of a single editable cell" <|
            \_ ->
                focusedAt "p2" "unit"
                    |> Result.andThen (onClipboard (attributes products) (Event.custom "cut" (Encode.object [])))
                    |> Expect.all
                        [ Result.map changedRows >> Expect.equal (Ok [ ( "p2", "Product 2", "" ) ])
                        , says "Cut 1 cell."
                        ]
        , test "emptying a range is one undo step and says how many cells" <|
            \_ ->
                let
                    emptied =
                        focusedAt "p1" "sku"
                            |> Result.andThen (shiftPress "p1" "sku" "ArrowRight")
                            |> Result.andThen (shiftPress "p1" "name" "ArrowDown")
                            |> Result.andThen (press "p2" "name" "Delete" False)
                in
                Expect.all
                    [ \_ -> emptied |> says "Emptied 2 of 4 cells."
                    , \_ -> emptied |> Result.andThen (mod "p2" "name" "z") |> Result.map (\state -> ( changedRows state, Grid.canUndo state )) |> Expect.equal (Ok ( [], False ))
                    , \_ -> emptied |> Result.andThen (mod "p2" "name" "z") |> says "Undone: emptying of 2 cells."
                    ]
                    ()
        , test "the announcements are in Norwegian" <|
            \_ ->
                let
                    attrs =
                        Grid.settings (Settings.withLocale Locale.nb Settings.default) :: attributes products

                    nbView state =
                        Grid.view identity attrs state |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__status" ]
                in
                Expect.all
                    [ \_ ->
                        focusedAt "p2" "name"
                            |> Result.andThen (onClipboard attrs (pasteEvent "a\tb"))
                            |> Result.map (nbView >> Query.has [ S.text "Limte inn 2 celler." ])
                            |> Result.withDefault (Expect.fail "no paste")
                    , \_ ->
                        focusedAt "p2" "name"
                            |> Result.andThen (onClipboard attrs (Event.custom "copy" (Encode.object [])))
                            |> Result.map (nbView >> Query.has [ S.text "Kopierte 1 celle." ])
                            |> Result.withDefault (Expect.fail "no copy")
                    ]
                    ()
        , test "a paste in a virtual grid writes the rows below the window too" <|
            \_ ->
                bigApply (bigCell "p1" "name") Event.focus start
                    |> Result.andThen
                        (\state ->
                            bigHtml state
                                |> Query.find [ S.class "klar-data-grid__clipboard" ]
                                |> Event.simulate (pasteEvent (String.join "\n" (List.repeat 100 "n")))
                                |> Event.toResult
                                |> Result.map (\msg -> Tuple.first (Grid.update msg state))
                        )
                    |> Result.map (\state -> Grid.changes (Grid.virtual :: attributes bigProducts) state |> List.length)
                    |> Expect.equal (Ok 100)
        ]
