module DataGridFillHandleTest exposing (suite)

{-| `Klar.DataGrid`: the fill handle, the pointer form of Mod+D and Mod+R. A drag of the
small square in the corner of the range (or of the focused cell) outlines the cells it
will fill and, let go, repeats the range's values over them.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Product =
    { sku : String, name : String, unit : String }


products : List Product
products =
    List.map (\i -> { sku = "p" ++ String.fromInt i, name = "Product " ++ String.fromInt i, unit = "box" }) (List.range 1 6)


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


norwegian : List (Grid.Attribute String Product Grid.Msg)
norwegian =
    Grid.settings (Settings.withLocale Locale.nb Settings.default) :: attributes


view : List (Grid.Attribute String Product Grid.Msg) -> Grid.State String -> Html Grid.Msg
view attrs state =
    Grid.view identity attrs state


start : Grid.State String
start =
    Grid.init "prices"


cell : String -> String -> String
cell row column =
    Grid.cellId Ids.string start row (Grid.columnId column)


type alias Step =
    Grid.State String -> Result String (Grid.State String)


{-| Send an event to the element found by these selectors and apply the message.
-}
on : List (Grid.Attribute String Product Grid.Msg) -> List S.Selector -> ( String, Encode.Value ) -> Step
on attrs selector event state =
    view attrs state
        |> Query.fromHtml
        |> Query.find selector
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


onCell : String -> String -> ( String, Encode.Value ) -> Step
onCell row column =
    on attributes [ S.id (cell row column) ]


handle : List S.Selector
handle =
    [ S.class "klar-data-grid__fill-handle" ]


grid : List S.Selector
grid =
    [ S.attribute (Attr.attribute "role" "grid") ]


key : { shift : Bool, mod : Bool } -> String -> ( String, Encode.Value )
key mods name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool mods.mod )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool mods.shift )
            , ( "altKey", Encode.bool False )
            ]
        )


focusedAt : String -> String -> Result String (Grid.State String)
focusedAt row column =
    onCell row column Event.focus start


shift : String -> String -> String -> Step
shift row column name =
    onCell row column (key { shift = True, mod = False } name)


press : String -> String -> String -> Step
press row column name =
    onCell row column (key { shift = False, mod = False } name)


mod : String -> String -> String -> Step
mod row column name =
    onCell row column (key { shift = False, mod = True } name)


{-| The main button pressed on the fill handle, by this kind of pointer.
-}
grab : String -> Step
grab pointer =
    on attributes handle (Event.custom "pointerdown" (Encode.object [ ( "pointerType", Encode.string pointer ), ( "button", Encode.int 0 ) ]))


{-| The mouse entered a cell, with these buttons held.
-}
enter : Int -> String -> String -> Step
enter buttons row column =
    onCell row column (Event.custom "pointerenter" (Encode.object [ ( "buttons", Encode.int buttons ) ]))


letGo : Step
letGo =
    on attributes grid (Event.custom "pointerup" (Encode.object []))


{-| A `pointermove` on the handle of a finger that holds it, the handle in the corner of
the name cell (the second column) of rows 36 pixels high, columns 100 pixels wide:
`offsetX` and `offsetY` are the pointer's place from the handle's own corner.
-}
moveTouch : { x : Float, y : Float } -> Step
moveTouch =
    touchOn "pointermove" Nothing


{-| A finger's event on the handle; with a next row at this distance (the row pitch, its
border included), else no next row (the row's own height is the pitch).
-}
touchOn : String -> Maybe Float -> { x : Float, y : Float } -> Step
touchOn eventName nextRow at =
    let
        column left =
            Encode.object [ ( "offsetLeft", Encode.float left ), ( "offsetWidth", Encode.float 100 ) ]

        sibling =
            case nextRow of
                Just pitch ->
                    [ ( "offsetTop", Encode.float 500 ), ( "nextElementSibling", Encode.object [ ( "offsetTop", Encode.float (500 + pitch) ) ] ) ]

                Nothing ->
                    []
    in
    on attributes
        handle
        (Event.custom eventName
            (Encode.object
                [ ( "pointerType", Encode.string "touch" )
                , ( "offsetX", Encode.float at.x )
                , ( "offsetY", Encode.float at.y )
                , ( "target"
                  , Encode.object
                        [ ( "offsetLeft", Encode.float 92 )
                        , ( "offsetTop", Encode.float 28 )
                        , ( "parentElement"
                          , Encode.object
                                [ ( "offsetLeft", Encode.float 100 )
                                , ( "parentElement"
                                  , Encode.object
                                        ([ ( "offsetHeight", Encode.float 36 )
                                         , ( "children", Encode.object [ ( "0", column 0 ), ( "1", column 100 ), ( "2", column 200 ) ] )
                                         ]
                                            ++ sibling
                                        )
                                  )
                                ]
                          )
                        ]
                  )
                ]
            )
        )


changedRows : Grid.State String -> List ( String, String, String )
changedRows state =
    Grid.changes attributes state |> List.map (\c -> ( c.id, c.after.name, c.after.unit ))


selectionOf : Grid.State String -> Maybe ( ( String, String ), ( String, String ) )
selectionOf state =
    Grid.selection Ids.string state
        |> Maybe.map (\r -> ( ( r.from.row, Grid.columnName r.from.column ), ( r.to.row, Grid.columnName r.to.column ) ))


focusedOf : Grid.State String -> Maybe ( String, String )
focusedOf state =
    Grid.focusedCell Ids.string state |> Maybe.map (\c -> ( c.row, Grid.columnName c.column ))


saysIn : List (Grid.Attribute String Product Grid.Msg) -> String -> Result String (Grid.State String) -> Expect.Expectation
saysIn attrs words result =
    case result of
        Ok state ->
            view attrs state |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__status" ] |> Query.has [ S.text words ]

        Err problem ->
            Expect.fail problem


says : String -> Result String (Grid.State String) -> Expect.Expectation
says =
    saysIn attributes


{-| What the view of a state shows, checked with a query.
-}
shows : (Query.Single Grid.Msg -> Expect.Expectation) -> Result String (Grid.State String) -> Expect.Expectation
shows check result =
    case result of
        Ok state ->
            view attributes state |> Query.fromHtml |> check

        Err problem ->
            Expect.fail problem


{-| Product of p1 and p2 selected, the focus on p2.
-}
twoNames : Result String (Grid.State String)
twoNames =
    focusedAt "p1" "name" |> Result.andThen (shift "p1" "name" "ArrowDown")


suite : Test
suite =
    describe "Klar.DataGrid fill handle"
        [ describe "where it is drawn"
            [ test "in the focused editable cell, hidden from assistive technology and no Tab stop" <|
                \_ ->
                    focusedAt "p2" "name"
                        |> shows
                            (Query.find [ S.id (cell "p2" "name") ]
                                >> Query.find handle
                                >> Query.has [ S.attribute (Attr.attribute "aria-hidden" "true") ]
                            )
            , test "it has no tabindex" <|
                \_ ->
                    focusedAt "p2" "name"
                        |> shows (Query.find handle >> Query.hasNot [ S.attribute (Attr.tabindex 0) ])
            , test "in the last cell of the range" <|
                \_ ->
                    twoNames
                        |> Result.andThen (shift "p2" "name" "ArrowRight")
                        |> shows (Query.find [ S.id (cell "p2" "unit") ] >> Query.has [ S.class "klar-data-grid__fill-handle" ])
            , test "only once" <|
                \_ ->
                    twoNames |> shows (Query.findAll handle >> Query.count (Expect.equal 1))
            , test "not on a read-only cell" <|
                \_ ->
                    focusedAt "p2" "sku" |> shows (Query.findAll handle >> Query.count (Expect.equal 0))
            , test "not while a cell is being edited" <|
                \_ ->
                    focusedAt "p2" "name"
                        |> Result.andThen (press "p2" "name" "Enter")
                        |> shows (Query.findAll handle >> Query.count (Expect.equal 0))
            , test "not in a grid without row ids (every cell read-only)" <|
                \_ ->
                    let
                        noIds =
                            List.drop 2 attributes
                    in
                    on noIds [ S.id (cell "0" "name") ] Event.focus start
                        |> Result.map (\state -> view noIds state |> Query.fromHtml |> Query.findAll handle |> Query.count (Expect.equal 0))
                        |> Result.withDefault (Expect.fail "no focus")
            ]
        , describe "a mouse drag"
            [ test "down from a cell fills the cells below with its text" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.andThen letGo
                        |> Expect.all
                            [ Result.map changedRows >> Expect.equal (Ok [ ( "p2", "Product 1", "box" ), ( "p3", "Product 1", "box" ) ])
                            , says "Filled 2 cells."
                            ]
            , test "the range then covers the source and the filled cells, the focus stays" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.andThen letGo
                        |> Result.map (\state -> ( selectionOf state, focusedOf state ))
                        |> Expect.equal (Ok ( Just ( ( "p1", "name" ), ( "p3", "name" ) ), Just ( "p1", "name" ) ))
            , test "a range of two rows repeats its values" <|
                \_ ->
                    twoNames
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p5" "name")
                        |> Result.andThen letGo
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p3", "Product 1", "box" ), ( "p4", "Product 2", "box" ), ( "p5", "Product 1", "box" ) ])
            , test "up: the row above the source takes its last row" <|
                \_ ->
                    focusedAt "p4" "name"
                        |> Result.andThen (shift "p4" "name" "ArrowDown")
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen letGo
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p2", "Product 4", "box" ), ( "p3", "Product 5", "box" ) ])
            , test "right" <|
                \_ ->
                    focusedAt "p2" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p2" "unit")
                        |> Result.andThen letGo
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p2", "Product 2", "Product 2" ) ])
            , test "left onto a read-only column: nothing changes and the status line says so" <|
                \_ ->
                    focusedAt "p2" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p2" "sku")
                        |> Result.andThen letGo
                        |> Expect.all
                            [ Result.map changedRows >> Expect.equal (Ok [])
                            , says "Nothing changed: the cell is read-only."
                            ]
            , test "one axis only: the one the pointer moved further along" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p3" "unit")
                        |> Result.andThen letGo
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p2", "Product 1", "box" ), ( "p3", "Product 1", "box" ) ])
            , test "the typed text of the source is what is written, through the column's rules" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (press "p1" "name" "Enter")
                        |> Result.andThen (on attributes [ S.id (Grid.inputId Ids.string start "p1" (Grid.columnId "name")) ] (Event.input "Crate"))
                        |> Result.andThen (on attributes [ S.id (Grid.inputId Ids.string start "p1" (Grid.columnId "name")) ] (key { shift = False, mod = False } "Enter"))
                        |> Result.andThen (onCell "p1" "name" Event.focus)
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen letGo
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p1", "Crate", "box" ), ( "p2", "Crate", "box" ) ])
            , test "the cells it will fill are outlined while it is dragged" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Expect.all
                            [ shows (Query.findAll [ S.class "klar-data-grid__fill-target" ] >> Query.count (Expect.equal 2))
                            , shows (Query.find [ S.id (cell "p3" "name") ] >> Query.has [ S.class "klar-data-grid__fill-target--bottom" ])
                            , shows (Query.find [ S.id (cell "p2" "name") ] >> Query.has [ S.class "klar-data-grid__fill-target--top" ])
                            ]
            , test "a fill is one undo step" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p4" "name")
                        |> Result.andThen letGo
                        |> Result.andThen (mod "p1" "name" "z")
                        |> Expect.all
                            [ Result.map (\state -> ( changedRows state, Grid.canUndo state )) >> Expect.equal (Ok ( [], False ))
                            , says "Undone: fill of 3 cells."
                            ]
            , test "back inside the source and let go: nothing is filled" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.andThen (enter 1 "p1" "name")
                        |> Result.andThen letGo
                        |> Result.map (\state -> ( changedRows state, Grid.canUndo state ))
                        |> Expect.equal (Ok ( [], False ))
            , test "a button let go outside the grid (seen at the next cell entered) cancels the drag" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.andThen (enter 0 "p5" "unit")
                        |> Expect.all
                            [ Result.map (\state -> ( changedRows state, Grid.canUndo state )) >> Expect.equal (Ok ( [], False ))
                            , Result.andThen (enter 1 "p4" "name") >> Result.map (always ()) >> Expect.err
                            ]
            , test "the focus leaving the grid cancels the drag" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.andThen (on attributes grid (Event.custom "focusout" (Encode.object [ ( "relatedTarget", Encode.object [ ( "id", Encode.string "search" ) ] ) ])))
                        |> Expect.all
                            [ Result.andThen letGo >> Result.map changedRows >> Expect.equal (Ok [])
                            , Result.andThen (enter 1 "p4" "name") >> Result.map (always ()) >> Expect.err
                            ]
            , test "the focus moving inside the grid keeps the drag" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (on attributes grid (Event.custom "focusout" (Encode.object [ ( "relatedTarget", Encode.object [ ( "id", Encode.string "prices_-_clipboard" ) ] ) ])))
                        |> Result.map (always ())
                        |> Expect.err
            , test "let go on a cell the view has not seen entered: it fills to that cell" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p2" "name")
                        |> Result.andThen (onCell "p4" "name" (Event.custom "pointerup" (Encode.object [])))
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p2", "Product 1", "box" ), ( "p3", "Product 1", "box" ), ( "p4", "Product 1", "box" ) ])
            , test "the same changes as Mod+D on the same range" <|
                \_ ->
                    let
                        byHandle =
                            focusedAt "p1" "name"
                                |> Result.andThen (shift "p1" "name" "ArrowRight")
                                |> Result.andThen (grab "mouse")
                                |> Result.andThen (enter 1 "p3" "unit")
                                |> Result.andThen letGo
                                |> Result.map (Grid.changes attributes)

                        byKeys =
                            focusedAt "p1" "name"
                                |> Result.andThen (shift "p1" "name" "ArrowRight")
                                |> Result.andThen (shift "p1" "unit" "ArrowDown")
                                |> Result.andThen (shift "p2" "unit" "ArrowDown")
                                |> Result.andThen (mod "p3" "unit" "d")
                                |> Result.map (Grid.changes attributes)
                    in
                    Expect.all
                        [ \_ -> byHandle |> Expect.equal byKeys
                        , \_ -> byHandle |> Result.map List.length |> Expect.equal (Ok 2)
                        ]
                        ()
            , test "a source of two columns filled left: the right column repeats first" <|
                \_ ->
                    let
                        wide =
                            [ Grid.ariaLabel "Price list"
                            , Grid.rowId Ids.string .sku
                            , Grid.remote (Remote.Loaded products)
                            , Grid.columns
                                [ Grid.text (Grid.columnId "sku") { header = "SKU", get = .sku, set = \v p -> { p | sku = v } }
                                , Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } }
                                , Grid.text (Grid.columnId "unit") { header = "Unit", get = .unit, set = \v p -> { p | unit = v } }
                                ]
                            ]

                        onWide domId event state =
                            on wide [ S.id domId ] event state
                    in
                    on wide [ S.id (cell "p2" "name") ] Event.focus start
                        |> Result.andThen (onWide (cell "p2" "name") (key { shift = True, mod = False } "ArrowRight"))
                        |> Result.andThen (on wide handle (Event.custom "pointerdown" (Encode.object [ ( "button", Encode.int 0 ) ])))
                        |> Result.andThen (onWide (cell "p2" "sku") (Event.custom "pointerenter" (Encode.object [ ( "buttons", Encode.int 1 ) ])))
                        |> Result.andThen (on wide grid (Event.custom "pointerup" (Encode.object [])))
                        |> Result.map (Grid.changes wide >> List.map (\c -> ( c.id, c.after.sku )))
                        |> Expect.equal (Ok [ ( "p2", "box" ) ])
            , test "the press starts no range drag" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.map selectionOf
                        |> Expect.equal (Ok Nothing)
            , test "in Norwegian" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.andThen letGo
                        |> saysIn norwegian "Fylte ut 2 celler."
            ]
        , describe "Escape"
            [ test "cancels the drag: nothing is filled and the range stays" <|
                \_ ->
                    twoNames
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p4" "name")
                        |> Result.andThen (press "p2" "name" "Escape")
                        |> Result.map (\state -> ( changedRows state, selectionOf state ))
                        |> Expect.equal (Ok ( [], Just ( ( "p1", "name" ), ( "p2", "name" ) ) ))
            , test "after it, a cell entered sends nothing" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (press "p1" "name" "Escape")
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.map (always ())
                        |> Expect.err
            , test "the outline goes with it" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "mouse")
                        |> Result.andThen (enter 1 "p3" "name")
                        |> Result.andThen (press "p1" "name" "Escape")
                        |> shows (Query.findAll [ S.class "klar-data-grid__fill-target" ] >> Query.count (Expect.equal 0))
            ]
        , describe "a finger"
            [ test "the cell under a finger that holds the handle comes from the handle's geometry" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "touch")
                        -- 28 + 80 = 108 pixels below the top of p1: the fourth row (p4)
                        |> Result.andThen (moveTouch { x = 4, y = 80 })
                        |> Result.andThen letGo
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p2", "Product 1", "box" ), ( "p3", "Product 1", "box" ), ( "p4", "Product 1", "box" ) ])
            , test "a finger moved across fills right" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "touch")
                        -- 100 + 92 + 60 = 252: the unit column
                        |> Result.andThen (moveTouch { x = 60, y = 2 })
                        |> Result.andThen letGo
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p1", "Product 1", "Product 1" ) ])
            , test "a move inside the same cell sends nothing" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "touch")
                        |> Result.andThen (moveTouch { x = 2, y = 2 })
                        |> Result.map (always ())
                        |> Expect.err
            , test "a finger let go on the handle (which holds it) fills to the cell under it then" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "touch")
                        |> Result.andThen (moveTouch { x = 4, y = 30 })
                        -- no view between the last move and the release: the release's own place
                        |> Result.andThen (touchOn "pointerup" Nothing { x = 4, y = 80 })
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p2", "Product 1", "box" ), ( "p3", "Product 1", "box" ), ( "p4", "Product 1", "box" ) ])
            , test "the row pitch is the distance to the next row, its border included" <|
                \_ ->
                    -- 28 + 115 = 143: three rows of 36 (108) and a bit, but under three of 48
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "touch")
                        |> Result.andThen (touchOn "pointermove" (Just 48) { x = 4, y = 115 })
                        |> Result.andThen letGo
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p2", "Product 1", "box" ), ( "p3", "Product 1", "box" ) ])
            , test "a touch that becomes a scroll (pointercancel) ends the drag" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (grab "touch")
                        |> Result.andThen (moveTouch { x = 4, y = 80 })
                        |> Result.andThen (on attributes grid (Event.custom "pointercancel" (Encode.object [])))
                        |> Result.andThen letGo
                        |> Result.map changedRows
                        |> Expect.equal (Ok [])
            ]
        , describe "the keys stay"
            [ test "Mod+D still fills down" <|
                \_ ->
                    focusedAt "p2" "name"
                        |> Result.andThen (mod "p2" "name" "d")
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p2", "Product 1", "box" ) ])
            ]
        ]
