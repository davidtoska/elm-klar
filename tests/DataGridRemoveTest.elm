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
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name_ )
            , ( "ctrlKey", Encode.bool mods.ctrl )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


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
        , test "the column is not in changes and leaves canSave alone" <|
            \_ ->
                Expect.all
                    [ \s -> Grid.changes attributes s |> List.length |> Expect.equal 0
                    , \s -> Grid.canSave attributes s |> Expect.equal True
                    ]
                    start
        , test "without rowId the grid is read-only and draws no Remove buttons" <|
            \_ ->
                Grid.view GridMsg (List.drop 3 attributes) start
                    |> Query.fromHtml
                    |> Query.findAll [ S.tag "button", S.class "klar-data-grid__remove" ]
                    |> Query.count (Expect.equal 0)
        ]
