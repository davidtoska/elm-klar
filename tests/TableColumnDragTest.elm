module TableColumnDragTest exposing (suite)

{-| A header of a table with `Table.columnMenu` is dragged with the mouse to move
its column. The drag is `Klar.Sortable.Machine`; these tests drive it with the
events the header and the table listen to, and give it the boxes of the header
cells that `Browser.Dom.getElement` would have given (a test cannot run the
command).
-}

import Dict
import Expect
import Html exposing (Html)
import Html.Attributes
import Json.Encode as Encode
import Klar.Remote exposing (Remote(..))
import Klar.Sortable.Machine as Machine
import Klar.Table.Columns as Columns
import Klar.Table.Config as Config
import Klar.Table.Header as Header
import Klar.Table.Layout exposing (PinSide(..))
import Klar.Table.State as State
import Klar.Table.Types as Types exposing (Model, Msg(..))
import Klar.Table.Update as Update
import Klar.Table.View as View
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.Table column drag"
        [ describe "the group a column moves in"
            [ test "a scrolling column moves among the scrolling columns" <|
                \_ ->
                    Header.groupOf "b" sides
                        |> Expect.equal [ "b", "c" ]
            , test "a pinned column moves among the columns pinned on its side" <|
                \_ ->
                    Header.groupOf "a" sides
                        |> Expect.equal [ "a", "a2" ]
            , test "a column that is not drawn has no group" <|
                \_ ->
                    Header.groupOf "x" sides
                        |> Expect.equal []
            ]
        , describe "the order after a drop"
            [ test "the column goes right behind its new left neighbour" <|
                \_ ->
                    Update.droppedOrder { key = "a", to = 2, placed = [ "b", "c", "a" ] } [ "a", "b", "c", "d" ]
                        |> Expect.equal [ "b", "c", "a", "d" ]
            , test "a hidden column keeps its place between the others" <|
                \_ ->
                    Update.droppedOrder { key = "a", to = 1, placed = [ "c", "a" ] } [ "a", "h", "c", "d" ]
                        |> Expect.equal [ "h", "c", "a", "d" ]
            , test "dropped first, it goes in front of its new right neighbour" <|
                \_ ->
                    Update.droppedOrder { key = "c", to = 0, placed = [ "c", "a" ] } [ "h", "a", "c" ]
                        |> Expect.equal [ "h", "c", "a" ]
            ]
        , describe "a drag of a header"
            [ test "dropped past the middle of the last header, the column goes last" <|
                \_ ->
                    start
                        |> drag "Order" 260
                        |> Result.andThen release
                        |> Result.map (.order >> shown)
                        |> Expect.equal (Ok [ "customer", "city", "number" ])
            , test "dropped in the first half of a header, the column goes before it" <|
                \_ ->
                    start
                        |> drag "City" 120
                        |> Result.andThen release
                        |> Result.map (.order >> shown)
                        |> Expect.equal (Ok [ "number", "city", "customer" ])
            , test "the live region says where the column is now" <|
                \_ ->
                    start
                        |> drag "Order" 260
                        |> Result.andThen release
                        |> Result.map
                            (\model ->
                                viewOf attributes model
                                    |> Query.fromHtml
                                    |> Query.find [ Selector.attribute (Html.Attributes.attribute "role" "status"), Selector.attribute (Html.Attributes.attribute "aria-live" "polite") ]
                                    |> Query.has [ Selector.text "Order moved to column 3 of 3." ]
                            )
                        |> Result.withDefault (Expect.fail "the drag did not work")
            , test "the moved column is the tab stop of the header row" <|
                \_ ->
                    start
                        |> drag "Order" 260
                        |> Result.andThen release
                        |> Result.map .headStop
                        |> Expect.equal (Ok (Just "number"))
            , test "a hidden column between keeps its place" <|
                \_ ->
                    { start | visibility = Dict.fromList [ ( "customer", False ) ] }
                        |> drag "Order" 260
                        |> Result.andThen release
                        |> Result.map .order
                        |> Expect.equal (Ok [ "customer", "city", "number" ])
            , test "the dragged header is marked and the line shows where it lands" <|
                \_ ->
                    start
                        |> drag "Order" 260
                        |> Result.map
                            (\model ->
                                let
                                    html =
                                        viewOf attributes model |> Query.fromHtml
                                in
                                Expect.all
                                    [ \_ -> html |> Query.find (header "Order") |> Query.has [ Selector.class "klar-table__th--lifted" ]
                                    , \_ -> html |> Query.find (header "City") |> Query.has [ Selector.class "klar-table__drop-marker--after" ]
                                    , \_ -> html |> Query.has [ Selector.class "klar-table__layer--move" ]
                                    ]
                                    ()
                            )
                        |> Result.withDefault (Expect.fail "the drag did not work")
            ]
        , describe "the edge of the pins"
            [ test "the drag of a scrolling column holds only the scrolling columns" <|
                \_ ->
                    startWith pinnedAttributes
                        |> dragWith pinnedAttributes "City" 10
                        |> Result.map (\model -> Maybe.map .order model.columnDrag.session)
                        |> Expect.equal (Ok (Just [ "customer", "city" ]))
            , test "dragged over the pinned column it lands first among the scrolling ones" <|
                \_ ->
                    startWith pinnedAttributes
                        |> dragWith pinnedAttributes "City" 10
                        |> Result.andThen (releaseWith pinnedAttributes)
                        |> Result.map .order
                        |> Expect.equal (Ok [ "number", "city", "customer" ])
            , test "a drag of a scrolling column scrolls the table at the edges, inside the pinned column" <|
                \_ ->
                    startWith pinnedAttributes
                        |> press pinnedAttributes "City" 250
                        |> Result.map (\model -> Maybe.map (\s -> ( s.scrolls, s.edges )) model.dragStart)
                        |> Expect.equal
                            (Ok
                                (Just
                                    ( True
                                    , { start = Just (Machine.itemDomId "orders-head" "number"), end = Nothing, endInset = 0 }
                                    )
                                )
                            )
            , test "a drag of a pinned column does not scroll the table" <|
                \_ ->
                    startWith pinnedAttributes
                        |> press pinnedAttributes "Order" 50
                        |> Result.map (\model -> Maybe.map .scrolls model.dragStart)
                        |> Expect.equal (Ok (Just False))
            , test "without pinned columns the strips are at the sides of the area" <|
                \_ ->
                    start
                        |> press attributes "Order" 50
                        |> Result.map (\model -> Maybe.map (\s -> ( s.scrolls, s.edges )) model.dragStart)
                        |> Expect.equal (Ok (Just ( True, { start = Nothing, end = Nothing, endInset = 0 } )))
            ]
        , describe "a press that is not a drag"
            [ test "a press let go without moving leaves the order and the sort button sorts" <|
                \_ ->
                    start
                        |> press attributes "Order" 50
                        |> Result.andThen release
                        |> Result.andThen
                            (\model ->
                                if model.columnDrag.session /= Nothing || model.order /= [] then
                                    Err "the press moved something"

                                else
                                    viewOf attributes model
                                        |> Query.fromHtml
                                        |> Query.find sortButton
                                        |> Event.simulate (Event.custom "click" (Encode.object [ ( "shiftKey", Encode.bool False ) ]))
                                        |> Event.toResult
                            )
                        |> Expect.equal (Ok (SortClicked "number" False))
            , test "under the threshold there is no layer, so the click lands on the header" <|
                \_ ->
                    start
                        |> press attributes "Order" 50
                        |> Result.andThen (moveTo attributes 52)
                        |> Result.map (\model -> viewOf attributes model |> Query.fromHtml |> Query.hasNot [ Selector.class "klar-table__layer--move" ])
                        |> Result.withDefault (Expect.fail "the press did not work")
            , test "Escape puts the column back" <|
                \_ ->
                    start
                        |> drag "Order" 260
                        |> Result.andThen
                            (\model ->
                                viewOf attributes model
                                    |> Query.fromHtml
                                    |> Event.simulate (Event.custom "keydown" (key "Escape"))
                                    |> Event.toResult
                                    |> Result.map (\msg -> Tuple.first (Update.step msg model))
                            )
                        |> Result.map (\model -> ( model.order, model.columnDrag.session, model.movedColumn ))
                        |> Expect.equal (Ok ( [], Nothing, Nothing ))
            , test "a finger does not start a drag (it scrolls the table)" <|
                \_ ->
                    viewOf attributes start
                        |> Query.fromHtml
                        |> Query.find sortButton
                        |> Event.simulate (Event.custom "pointerdown" (pointer "touch" 50))
                        |> Event.toResult
                        |> Result.toMaybe
                        |> Expect.equal Nothing
            , test "without the column menu a header does not drag" <|
                \_ ->
                    viewOf [ Config.columns columns, Config.remote (Loaded rows) ] start
                        |> Query.fromHtml
                        |> Query.find sortButton
                        |> Event.simulate (Event.custom "pointerdown" (pointer "mouse" 50))
                        |> Event.toResult
                        |> Result.toMaybe
                        |> Expect.equal Nothing
            ]
        ]



-- THE TABLE


type alias Row =
    { number : String, customer : String, city : String }


rows : List Row
rows =
    [ { number = "ORD-1", customer = "Acme", city = "Oslo" }
    , { number = "ORD-2", customer = "Brix", city = "Bergen" }
    ]


columns : List (Types.Column Row Msg)
columns =
    [ Columns.text (Types.ColumnId "number") "Order" .number []
    , Columns.text (Types.ColumnId "customer") "Customer" .customer []
    , Columns.text (Types.ColumnId "city") "City" .city []
    ]


attributes : List (Types.Attribute String Row Msg)
attributes =
    [ Config.columns columns, Config.remote (Loaded rows), Config.columnMenu ]


pinnedAttributes : List (Types.Attribute String Row Msg)
pinnedAttributes =
    [ Config.columns
        [ Columns.text (Types.ColumnId "number") "Order" .number [ Columns.pinned ]
        , Columns.text (Types.ColumnId "customer") "Customer" .customer []
        , Columns.text (Types.ColumnId "city") "City" .city []
        ]
    , Config.remote (Loaded rows)
    , Config.columnMenu
    ]


sides : List ( String, Maybe PinSide )
sides =
    [ ( "a", Just PinStart ), ( "a2", Just PinStart ), ( "b", Nothing ), ( "c", Nothing ), ( "z", Just PinEnd ) ]


start : Model
start =
    startWith attributes


startWith : List (Types.Attribute String Row Msg) -> Model
startWith _ =
    case State.init "orders" of
        Types.State model ->
            model


viewOf : List (Types.Attribute String Row Msg) -> Model -> Html Msg
viewOf attrs model =
    View.view identity attrs (Types.State model)


{-| The order as drawn: an order the user never changed is the declared one.
-}
shown : List String -> List String
shown order =
    if List.isEmpty order then
        [ "number", "customer", "city" ]

    else
        order


header : String -> List Selector.Selector
header title =
    [ Selector.tag "th", Selector.containing [ Selector.text title ] ]


sortButton : List Selector.Selector
sortButton =
    [ Selector.class "klar-table__sort", Selector.containing [ Selector.text "Order" ] ]



-- THE MOUSE


pointer : String -> Float -> Encode.Value
pointer kind x =
    Encode.object
        [ ( "pointerType", Encode.string kind )
        , ( "button", Encode.int 0 )
        , ( "isPrimary", Encode.bool True )
        , ( "pageX", Encode.float x )
        , ( "pageY", Encode.float 15 )
        , ( "clientX", Encode.float x )
        , ( "clientY", Encode.float 15 )
        ]


mouse : Float -> Int -> Encode.Value
mouse x buttons =
    Encode.object
        [ ( "pageX", Encode.float x )
        , ( "pageY", Encode.float 15 )
        , ( "clientX", Encode.float x )
        , ( "clientY", Encode.float 15 )
        , ( "buttons", Encode.int buttons )
        ]


key : String -> Encode.Value
key name =
    Encode.object
        [ ( "key", Encode.string name )
        , ( "ctrlKey", Encode.bool False )
        , ( "metaKey", Encode.bool False )
        , ( "altKey", Encode.bool False )
        , ( "shiftKey", Encode.bool False )
        , ( "isComposing", Encode.bool False )
        , ( "keyCode", Encode.int 0 )
        , ( "repeat", Encode.bool False )
        ]


{-| The main mouse button goes down on the sort button of the header with this
title, at `x`; then the boxes of the headers arrive: 100 pixels each, side by side
from 0, in the order they are drawn.
-}
press : List (Types.Attribute String Row Msg) -> String -> Float -> Model -> Result String Model
press attrs title x model =
    viewOf attrs model
        |> Query.fromHtml
        |> Query.find [ Selector.class "klar-table__sort", Selector.containing [ Selector.text title ] ]
        |> Event.simulate (Event.custom "pointerdown" (pointer "mouse" x))
        |> Event.toResult
        |> Result.map (\msg -> measure attrs (Tuple.first (Update.step msg model)))


measure : List (Types.Attribute String Row Msg) -> Model -> Model
measure attrs model =
    case model.columnDrag.session of
        Just session ->
            List.foldl
                (\colId current ->
                    Tuple.first
                        (Update.step
                            (ColumnDrag
                                (Machine.Measured session.serial
                                    colId
                                    (Ok { x = toFloat (100 * drawnIndex attrs colId), y = 0, width = 100, height = 30 })
                                )
                            )
                            current
                        )
                )
                model
                session.order

        Nothing ->
            model


drawnIndex : List (Types.Attribute String Row Msg) -> String -> Int
drawnIndex _ colId =
    case colId of
        "number" ->
            0

        "customer" ->
            1

        _ ->
            2


moveTo : List (Types.Attribute String Row Msg) -> Float -> Model -> Result String Model
moveTo attrs x model =
    viewOf attrs model
        |> Query.fromHtml
        |> Event.simulate (Event.custom "mousemove" (mouse x 1))
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Update.step msg model))


drag : String -> Float -> Model -> Result String Model
drag =
    dragWith attributes


{-| Press the header with this title in its middle and move the mouse to `x`.
-}
dragWith : List (Types.Attribute String Row Msg) -> String -> Float -> Model -> Result String Model
dragWith attrs title x model =
    let
        middle =
            toFloat (100 * drawnIndex attrs (idOf title)) + 50
    in
    press attrs title middle model
        |> Result.andThen (moveTo attrs x)


idOf : String -> String
idOf title =
    case title of
        "Order" ->
            "number"

        "Customer" ->
            "customer"

        _ ->
            "city"


release : Model -> Result String Model
release =
    releaseWith attributes


releaseWith : List (Types.Attribute String Row Msg) -> Model -> Result String Model
releaseWith attrs model =
    viewOf attrs model
        |> Query.fromHtml
        |> Event.simulate (Event.custom "mouseup" (mouse 0 0))
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Update.step msg model))
