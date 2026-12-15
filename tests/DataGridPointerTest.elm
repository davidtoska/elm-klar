module DataGridPointerTest exposing (suite)

{-| `Klar.DataGrid`: a pointer drag that selects a range, a second tap on the focused
cell that starts editing, and Tab and Enter moving inside a range.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Remote as Remote
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Product =
    { sku : String, name : String, unit : String }


products : List Product
products =
    List.map (\i -> { sku = "p" ++ String.fromInt i, name = "Product " ++ String.fromInt i, unit = "box" }) (List.range 1 25)


attributes : List (Grid.Attribute String Product Grid.Msg)
attributes =
    [ Grid.ariaLabel "Price list"
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded products)
    , Grid.columns
        [ Grid.text (Grid.columnId "sku") { header = "SKU", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly
        , Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } }
        , Grid.text (Grid.columnId "unit") { header = "Unit", get = .unit, set = \v p -> { p | unit = v } }
        ]
    ]


{-| The unit column read-only on p2 only, and a computed column.
-}
lockedAttributes : List (Grid.Attribute String Product Grid.Msg)
lockedAttributes =
    [ Grid.ariaLabel "Price list"
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded products)
    , Grid.columns
        [ Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } }
        , Grid.text (Grid.columnId "unit") { header = "Unit", get = .unit, set = \v p -> { p | unit = v } }
            |> Grid.readOnlyWhen (\p -> p.sku == "p2")
        , Grid.computed (Grid.columnId "label") { header = "Label", get = \p -> p.name ++ " / " ++ p.unit }
        ]
    ]


{-| Focus a cell of `lockedAttributes`, tap it again (with this pointer type) and click.
-}
tapTwiceLocked : String -> String -> String -> Result String (Grid.State String)
tapTwiceLocked pointer row column =
    let
        at =
            on lockedAttributes [ S.id (cell row column) ]
    in
    at Event.focus start
        |> Result.andThen (at (pointerDown { pointer = pointer, shift = False, active = "prices_-_clipboard" }))
        |> Result.andThen (at Event.click)


type alias Step =
    Grid.State String -> Result String (Grid.State String)


start : Grid.State String
start =
    Grid.init "prices"


cell : String -> String -> String
cell row column =
    Grid.cellId Ids.string start row (Grid.columnId column)


input : String -> String -> String
input row column =
    Grid.inputId Ids.string start row (Grid.columnId column)


{-| Send an event to the element with this DOM id and apply the message.
-}
on : List (Grid.Attribute String Product Grid.Msg) -> List S.Selector -> ( String, Encode.Value ) -> Step
on attrs selector event state =
    Grid.view identity attrs state
        |> Query.fromHtml
        |> Query.find selector
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


onCell : String -> String -> ( String, Encode.Value ) -> Step
onCell row column =
    on attributes [ S.id (cell row column) ]


key : { shift : Bool } -> String -> ( String, Encode.Value )
key mods name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool mods.shift )
            , ( "altKey", Encode.bool False )
            ]
        )


press : String -> String -> String -> Step
press row column name =
    onCell row column (key { shift = False } name)


shiftPress : String -> String -> String -> Step
shiftPress row column name =
    onCell row column (key { shift = True } name)


pressInInput : { shift : Bool } -> String -> String -> String -> Step
pressInInput mods row column name =
    on attributes [ S.id (input row column) ] (key mods name)


typeInInput : String -> String -> String -> Step
typeInInput row column text =
    on attributes [ S.id (input row column) ] (Event.input text)


pointerDown : { pointer : String, shift : Bool, active : String } -> ( String, Encode.Value )
pointerDown how =
    Event.custom "pointerdown"
        (Encode.object
            [ ( "pointerType", Encode.string how.pointer )
            , ( "button", Encode.int 0 )
            , ( "shiftKey", Encode.bool how.shift )
            , ( "target", Encode.object [ ( "ownerDocument", Encode.object [ ( "activeElement", Encode.object [ ( "id", Encode.string how.active ) ] ) ] ) ] )
            ]
        )


mouseDown : String -> String -> Step
mouseDown row column =
    onCell row column (pointerDown { pointer = "mouse", shift = False, active = "" })


enter : Int -> String -> String -> Step
enter buttons row column =
    onCell row column (entered buttons "prices_-_clipboard")


{-| A `pointermove` of this pointer type near the bottom of a window 800px high.
-}
moved : String -> ( String, Encode.Value )
moved pointer =
    Event.custom "pointermove"
        (Encode.object
            [ ( "pointerType", Encode.string pointer )
            , ( "pageX", Encode.float 200 )
            , ( "pageY", Encode.float 790 )
            , ( "clientY", Encode.float 790 )
            ]
        )


{-| A `pointerenter` with these buttons held, the page's active element having this id.
-}
entered : Int -> String -> ( String, Encode.Value )
entered buttons active =
    Event.custom "pointerenter"
        (Encode.object
            [ ( "buttons", Encode.int buttons )
            , ( "target", Encode.object [ ( "ownerDocument", Encode.object [ ( "activeElement", Encode.object [ ( "id", Encode.string active ) ] ) ] ) ] )
            ]
        )


focusOn : String -> String -> Step
focusOn row column =
    onCell row column Event.focus


{-| A touch on a cell; `focused` says whether the grid's clipboard box had the focus.
-}
touch : Bool -> String -> String -> Step
touch focused row column =
    onCell row
        column
        (pointerDown
            { pointer = "touch"
            , shift = False
            , active =
                if focused then
                    "prices_-_clipboard"

                else
                    "elsewhere"
            }
        )


click : String -> String -> Step
click row column =
    onCell row column Event.click


selectionOf : Grid.State String -> Maybe ( ( String, String ), ( String, String ) )
selectionOf state =
    Grid.selection Ids.string state
        |> Maybe.map (\r -> ( ( r.from.row, Grid.columnName r.from.column ), ( r.to.row, Grid.columnName r.to.column ) ))


focusedOf : Grid.State String -> Maybe ( String, String )
focusedOf state =
    Grid.focusedCell Ids.string state |> Maybe.map (\c -> ( c.row, Grid.columnName c.column ))


editingOf : Grid.State String -> Maybe ( String, String )
editingOf state =
    Grid.editing Ids.string state |> Maybe.map (\c -> ( c.row, Grid.columnName c.column ))


{-| The focused cell and the range.
-}
placeOf : Grid.State String -> { focus : Maybe ( String, String ), range : Maybe ( ( String, String ), ( String, String ) ) }
placeOf state =
    { focus = focusedOf state, range = selectionOf state }


{-| A range over two rows of the name and unit columns, the focus on p2 / unit.
-}
ranged : Result String (Grid.State String)
ranged =
    shiftPress "p1" "name" "ArrowDown" start |> Result.andThen (shiftPress "p2" "name" "ArrowRight")


box : Maybe ( ( String, String ), ( String, String ) )
box =
    Just ( ( "p1", "name" ), ( "p2", "unit" ) )


suite : Test
suite =
    describe "Klar.DataGrid pointer, touch and range cycling"
        [ describe "drag to select"
            [ test "pressing a cell and entering another with the button held selects the box" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (focusOn "p1" "name")
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen (enter 1 "p3" "unit")
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p3", "unit" ), range = Just ( ( "p1", "name" ), ( "p3", "unit" ) ) })
            , test "the drag's range is the one Shift+Arrow makes (back to the start: no range)" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (enter 1 "p2" "unit")
                        |> Result.andThen (enter 1 "p1" "name")
                        |> Result.map selectionOf
                        |> Expect.equal (Ok Nothing)
            , test "a mouse moving during a drag is heard on the grid (for the scroll at its edges) and changes no range" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen (on attributes [ S.attribute (Attr.attribute "role" "grid") ] (moved "mouse"))
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p2", "name" ), range = Just ( ( "p1", "name" ), ( "p2", "name" ) ) })
            , test "the clipboard box blurred to nowhere as it moves to the entered cell keeps the drag" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen (on attributes [ S.attribute (Attr.attribute "role" "grid") ] (Event.custom "focusout" (Encode.object [ ( "relatedTarget", Encode.null ) ])))
                        |> Result.map (always ())
                        |> Expect.err
            , test "after that blur the drag goes on to the next cell" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen (enter 1 "p3" "unit")
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p3", "unit" ), range = Just ( ( "p1", "name" ), ( "p3", "unit" ) ) })
            , test "the focus going to an element outside the grid ends the drag" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen (on attributes [ S.attribute (Attr.attribute "role" "grid") ] (Event.custom "focusout" (Encode.object [ ( "relatedTarget", Encode.object [ ( "id", Encode.string "search" ) ] ) ])))
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.map (always ())
                        |> Expect.err
            , test "a pointer moving with no drag going on sends nothing" <|
                \_ ->
                    on attributes [ S.attribute (Attr.attribute "role" "grid") ] (moved "mouse") start
                        |> Result.map (always ())
                        |> Expect.err
            , test "a pen or a touch moving is no range drag's" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (on attributes [ S.attribute (Attr.attribute "role" "grid") ] (moved "touch"))
                        |> Result.map (always ())
                        |> Expect.err
            , test "a cell entered with no drag going on sends nothing" <|
                \_ ->
                    enter 1 "p2" "name" start |> Result.map (always ()) |> Expect.err
            , test "letting go on the grid ends the drag" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen (on attributes [ S.attribute (Attr.attribute "role" "grid") ] (Event.custom "pointerup" (Encode.object [])))
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.map (always ())
                        |> Expect.err
            , test "a cell entered with no button held (let go outside the grid) ends the drag and keeps the range" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen (enter 0 "p3" "unit")
                        |> Result.map selectionOf
                        |> Expect.equal (Ok (Just ( ( "p1", "name" ), ( "p2", "name" ) )))
            , test "a cell entered while the grid does not hold the focus (a press outside it) ends the drag" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (onCell "p3" "unit" (entered 1 "search"))
                        |> Result.andThen (enter 1 "p4" "unit")
                        |> Result.map (always ())
                        |> Expect.err
            , test "a cell entered while the pressed cell itself has the focus (the box takes it a frame later) extends" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (onCell "p2" "name" (entered 1 (cell "p1" "name")))
                        |> Result.map selectionOf
                        |> Expect.equal (Ok (Just ( ( "p1", "name" ), ( "p2", "name" ) )))
            , test "letting go is heard also when no drag is known (a click faster than a view)" <|
                \_ ->
                    on attributes [ S.attribute (Attr.attribute "role" "grid") ] (Event.custom "pointerup" (Encode.object [])) start
                        |> Result.map selectionOf
                        |> Expect.equal (Ok Nothing)
            , test "Escape during a drag ends the drag and the range" <|
                \_ ->
                    mouseDown "p1" "name" start
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen (press "p2" "name" "Escape")
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.map (always ())
                        |> Expect.err
            , test "a pen starts no drag" <|
                \_ ->
                    onCell "p1" "name" (pointerDown { pointer = "pen", shift = False, active = "" }) start
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.map (always ())
                        |> Expect.err
            , test "the grid draws the dragging modifier only during a drag" <|
                \_ ->
                    case mouseDown "p1" "name" start of
                        Ok state ->
                            Expect.all
                                [ \_ -> Grid.view identity attributes state |> Query.fromHtml |> Query.has [ S.class "klar-data-grid__table--dragging" ]
                                , \_ -> Grid.view identity attributes start |> Query.fromHtml |> Query.hasNot [ S.class "klar-data-grid__table--dragging" ]
                                ]
                                ()

                        Err message ->
                            Expect.fail message
            , test "a drag with Shift extends from the focused cell" <|
                \_ ->
                    focusOn "p1" "name" start
                        |> Result.andThen (onCell "p3" "name" (pointerDown { pointer = "mouse", shift = True, active = "" }))
                        |> Result.andThen (enter 1 "p4" "unit")
                        |> Result.map selectionOf
                        |> Expect.equal (Ok (Just ( ( "p1", "name" ), ( "p4", "unit" ) )))
            , test "a touch starts no drag" <|
                \_ ->
                    touch False "p1" "name" start
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.map (always ())
                        |> Expect.err
            , test "a drag works in a virtual grid" <|
                \_ ->
                    let
                        virtual =
                            Grid.virtual :: attributes
                    in
                    on virtual [ S.id (cell "p1" "name") ] (pointerDown { pointer = "mouse", shift = False, active = "" }) start
                        |> Result.andThen (on virtual [ S.id (cell "p4" "unit") ] (entered 1 "prices_-_clipboard"))
                        |> Result.map selectionOf
                        |> Expect.equal (Ok (Just ( ( "p1", "name" ), ( "p4", "unit" ) )))
            ]
        , describe "tap to edit"
            [ test "a first tap only focuses: its click starts no edit" <|
                \_ ->
                    touch False "p2" "name" start
                        |> Result.andThen (click "p2" "name")
                        |> Result.map (always ())
                        |> Expect.err
            , test "a tap on the cell that has the focus starts editing with its text" <|
                \_ ->
                    focusOn "p2" "name" start
                        |> Result.andThen (touch True "p2" "name")
                        |> Result.andThen (click "p2" "name")
                        |> Result.map editingOf
                        |> Expect.equal (Ok (Just ( "p2", "name" )))
            , test "a tap on another cell while the grid has the focus only focuses" <|
                \_ ->
                    focusOn "p2" "name" start
                        |> Result.andThen (touch True "p3" "name")
                        |> Result.andThen (click "p3" "name")
                        |> Result.map (always ())
                        |> Expect.err
            , test "the Tab stop's cell tapped while the focus is elsewhere on the page only focuses" <|
                \_ ->
                    focusOn "p2" "name" start
                        |> Result.andThen (touch False "p2" "name")
                        |> Result.andThen (click "p2" "name")
                        |> Result.map (always ())
                        |> Expect.err
            , test "a touch that becomes a scroll (pointercancel) drops the tap mark" <|
                \_ ->
                    focusOn "p2" "name" start
                        |> Result.andThen (touch True "p2" "name")
                        |> Result.andThen (on attributes [ S.attribute (Attr.attribute "role" "grid") ] (Event.custom "pointercancel" (Encode.object [])))
                        |> Result.andThen (click "p2" "name")
                        |> Result.map (always ())
                        |> Expect.err
            , test "a mouse click on the focused cell starts no edit" <|
                \_ ->
                    focusOn "p2" "name" start
                        |> Result.andThen (onCell "p2" "name" (pointerDown { pointer = "mouse", shift = False, active = "prices_-_clipboard" }))
                        |> Result.andThen (click "p2" "name")
                        |> Result.map (always ())
                        |> Expect.err
            , test "a second tap on a read-only cell does not edit it" <|
                \_ ->
                    focusOn "p2" "sku" start
                        |> Result.andThen (touch True "p2" "sku")
                        |> Result.andThen (click "p2" "sku")
                        |> Result.map editingOf
                        |> Expect.equal (Ok Nothing)
            , test "a second tap with a pen starts editing too" <|
                \_ ->
                    tapTwiceLocked "pen" "p1" "name"
                        |> Result.map editingOf
                        |> Expect.equal (Ok (Just ( "p1", "name" )))
            , test "a second tap on a cell of a readOnlyWhen column edits it on a row it does not lock" <|
                \_ ->
                    tapTwiceLocked "touch" "p1" "unit"
                        |> Result.map editingOf
                        |> Expect.equal (Ok (Just ( "p1", "unit" )))
            , test "a second tap on a cell readOnlyWhen locks does not edit it" <|
                \_ ->
                    tapTwiceLocked "touch" "p2" "unit"
                        |> Result.map editingOf
                        |> Expect.equal (Ok Nothing)
            , test "a second tap on a computed cell does not edit it" <|
                \_ ->
                    tapTwiceLocked "touch" "p1" "label"
                        |> Result.map editingOf
                        |> Expect.equal (Ok Nothing)
            ]
        , describe "Tab and Enter inside a range"
            [ test "Tab moves along the range's row and wraps from its last cell to its first; the range stays" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Tab")
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p1", "name" ), range = box })
            , test "Tab again goes to the next cell of the row" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Tab")
                        |> Result.andThen (press "p1" "name" "Tab")
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p1", "unit" ), range = box })
            , test "Tab at the end of a row wraps to the next row" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Tab")
                        |> Result.andThen (press "p1" "name" "Tab")
                        |> Result.andThen (press "p1" "unit" "Tab")
                        |> Result.map focusedOf
                        |> Expect.equal (Ok (Just ( "p2", "name" )))
            , test "Shift+Tab goes back, from the first cell to the last" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Tab")
                        |> Result.andThen (shiftPress "p1" "name" "Tab")
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p2", "unit" ), range = box })
            , test "Tab passes over read-only cells in the range" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowLeft" start
                        |> Result.andThen (shiftPress "p1" "sku" "ArrowDown")
                        |> Result.andThen (press "p2" "sku" "Tab")
                        |> Result.andThen (press "p2" "name" "Tab")
                        |> Result.map focusedOf
                        |> Expect.equal (Ok (Just ( "p1", "name" )))
            , test "Tab without a range is left to the browser (it leaves the grid)" <|
                \_ ->
                    press "p2" "name" "Tab" start |> Result.map (always ()) |> Expect.err
            , test "Escape after Tab inside a range ends the range on the focused cell" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Tab")
                        |> Result.andThen (press "p1" "name" "Escape")
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p1", "name" ), range = Nothing })
            , test "F2 starts editing in a range, and the range stays" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "F2")
                        |> Result.map (\state -> ( editingOf state, selectionOf state ))
                        |> Expect.equal (Ok ( Just ( "p2", "unit" ), box ))
            , test "Enter in a range (not editing) moves down the range's column, wrapping from its last cell to its first; the range stays and nothing is edited" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Enter")
                        |> Result.map (\state -> ( placeOf state, editingOf state ))
                        |> Expect.equal (Ok ( { focus = Just ( "p1", "name" ), range = box }, Nothing ))
            , test "Enter again goes down the column" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Enter")
                        |> Result.andThen (press "p1" "name" "Enter")
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p2", "name" ), range = box })
            , test "Enter at the bottom of the range's column goes to the top of the next column" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Enter")
                        |> Result.andThen (press "p1" "name" "Enter")
                        |> Result.andThen (press "p2" "name" "Enter")
                        |> Result.map focusedOf
                        |> Expect.equal (Ok (Just ( "p1", "unit" )))
            , test "Shift+Enter in a range goes up, from the top of a column to the bottom of the one before" <|
                \_ ->
                    ranged
                        |> Result.andThen (shiftPress "p2" "unit" "Enter")
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p1", "unit" ), range = box })
            , test "Enter passes over read-only cells in the range" <|
                \_ ->
                    shiftPress "p1" "name" "ArrowLeft" start
                        |> Result.andThen (shiftPress "p1" "sku" "ArrowDown")
                        |> Result.andThen (press "p2" "sku" "Enter")
                        |> Result.andThen (shiftPress "p1" "name" "Enter")
                        |> Result.map focusedOf
                        |> Expect.equal (Ok (Just ( "p2", "name" )))
            , test "Enter without a range still starts editing" <|
                \_ ->
                    press "p2" "name" "Enter" start
                        |> Result.map editingOf
                        |> Expect.equal (Ok (Just ( "p2", "name" )))
            , test "Enter while editing in a range keeps the text and moves down the column, wrapping to the next column" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Tab")
                        |> Result.andThen (press "p1" "name" "F2")
                        |> Result.andThen (typeInInput "p1" "name" "Drill")
                        |> Result.andThen (pressInInput { shift = False } "p1" "name" "Enter")
                        |> Result.map
                            (\state ->
                                ( placeOf state
                                , editingOf state
                                , Grid.changes attributes state |> List.map (\change -> ( change.id, change.after.name ))
                                )
                            )
                        |> Expect.equal (Ok ( { focus = Just ( "p2", "name" ), range = box }, Nothing, [ ( "p1", "Drill" ) ] ))
            , test "Enter at the bottom of a range's column goes to the top of the next column" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Tab")
                        |> Result.andThen (press "p1" "name" "Tab")
                        |> Result.andThen (press "p1" "unit" "Tab")
                        |> Result.andThen (press "p2" "name" "F2")
                        |> Result.andThen (pressInInput { shift = False } "p2" "name" "Enter")
                        |> Result.map focusedOf
                        |> Expect.equal (Ok (Just ( "p1", "unit" )))
            , test "Tab while editing in a range moves along the row and wraps" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "F2")
                        |> Result.andThen (pressInInput { shift = False } "p2" "unit" "Tab")
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p1", "name" ), range = box })
            , test "Shift+Enter while editing in a range goes back up, from the first cell to the last" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Tab")
                        |> Result.andThen (press "p1" "name" "F2")
                        |> Result.andThen (pressInInput { shift = True } "p1" "name" "Enter")
                        |> Result.map focusedOf
                        |> Expect.equal (Ok (Just ( "p2", "unit" )))
            , test "a Shift+Arrow after Tab moves the range's far corner and the focus stays" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Tab")
                        |> Result.andThen (shiftPress "p1" "name" "ArrowDown")
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p1", "name" ), range = Just ( ( "p1", "name" ), ( "p3", "unit" ) ) })
            , test "a Shift+Arrow after Tab that would leave the focus outside makes the box from the anchor, the focus on the new corner" <|
                \_ ->
                    ranged
                        |> Result.andThen (press "p2" "unit" "Tab")
                        |> Result.andThen (press "p1" "name" "Tab")
                        |> Result.andThen (shiftPress "p1" "unit" "ArrowLeft")
                        |> Result.map placeOf
                        |> Expect.equal (Ok { focus = Just ( "p2", "name" ), range = Just ( ( "p1", "name" ), ( "p2", "name" ) ) })
            , test "with a range the clipboard box is described by how to end it" <|
                \_ ->
                    case ranged of
                        Ok state ->
                            Grid.view identity attributes state
                                |> Query.fromHtml
                                |> Query.find [ S.id "prices_-_clipboard_-_range" ]
                                |> Query.has [ S.text "Escape ends the range." ]

                        Err message ->
                            Expect.fail message
            , test "the cells of the range stay selected while the focus is inside it" <|
                \_ ->
                    case ranged |> Result.andThen (press "p2" "unit" "Tab") of
                        Ok state ->
                            Grid.view identity attributes state
                                |> Query.fromHtml
                                |> Query.findAll [ S.attribute (Attr.attribute "aria-selected" "true") ]
                                |> Query.count (Expect.equal 4)

                        Err message ->
                            Expect.fail message
            ]
        ]
