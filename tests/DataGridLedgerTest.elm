module DataGridLedgerTest exposing (suite)

{-| `Klar.DataGrid` as a journal-entry grid uses it: a modified Enter left to the page (a
save shortcut), a save while a cell is being edited, a paste that needs more rows and a
money column whose currency follows the model.
-}

import Expect
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Money as Money exposing (Currency, Money)
import Klar.Remote as Remote
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Line =
    { id : String, text : String, amount : Maybe Money }


lines : List Line
lines =
    List.map (\i -> { id = "l" ++ String.fromInt i, text = "Line " ++ String.fromInt i, amount = Nothing }) (List.range 1 3)


amount : Grid.ColumnId
amount =
    Grid.columnId "amount"


attributesIn : Currency -> List Line -> List (Grid.Attribute String Line Grid.Msg)
attributesIn currency rows =
    [ Grid.ariaLabel "Journal entry"
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded rows)
    , Grid.columns
        [ Grid.text (Grid.columnId "text") { header = "Text", get = .text, set = \v l -> { l | text = v } }
        , Grid.money currency amount { header = "Amount", get = .amount, set = \v l -> { l | amount = v } }
        ]
    ]


attributes : List (Grid.Attribute String Line Grid.Msg)
attributes =
    attributesIn Money.nok lines


start : Grid.State String
start =
    Grid.init "entry"


cell : String -> String -> String
cell row column =
    Grid.cellId Ids.string start row (Grid.columnId column)


input : String -> String -> String
input row column =
    Grid.inputId Ids.string start row (Grid.columnId column)


key : { key : String, ctrl : Bool, meta : Bool, shift : Bool, alt : Bool } -> ( String, Encode.Value )
key k =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string k.key )
            , ( "ctrlKey", Encode.bool k.ctrl )
            , ( "metaKey", Encode.bool k.meta )
            , ( "shiftKey", Encode.bool k.shift )
            , ( "altKey", Encode.bool k.alt )
            ]
        )


plain : String -> ( String, Encode.Value )
plain name =
    key { key = name, ctrl = False, meta = False, shift = False, alt = False }


{-| The message (if any) an event on an element sends, drawn with these attributes.
-}
sent : List (Grid.Attribute String Line Grid.Msg) -> String -> ( String, Encode.Value ) -> Grid.State String -> Result String Grid.Msg
sent attrs domId event state =
    Grid.view identity attrs state
        |> Query.fromHtml
        |> Query.find [ S.id domId ]
        |> Event.simulate event
        |> Event.toResult


on : List (Grid.Attribute String Line Grid.Msg) -> String -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
on attrs domId event state =
    sent attrs domId event state |> Result.map (\msg -> Tuple.first (Grid.update msg state))


{-| Enter on a cell, then the text typed (not committed).
-}
typing : String -> String -> String -> Result String (Grid.State String)
typing row column value =
    on attributes (cell row column) (plain "Enter") start
        |> Result.andThen (on attributes (input row column) (Event.input value))


commitWith : List (Grid.Attribute String Line Grid.Msg) -> String -> String -> Grid.State String -> Result String (Grid.State String)
commitWith attrs row column =
    on attrs (input row column) (plain "Enter")


modifiedEnters : List { key : String, ctrl : Bool, meta : Bool, shift : Bool, alt : Bool }
modifiedEnters =
    [ { key = "Enter", ctrl = True, meta = False, shift = False, alt = False }
    , { key = "Enter", ctrl = True, meta = False, shift = True, alt = False }
    , { key = "Enter", ctrl = False, meta = True, shift = False, alt = False }
    , { key = "Enter", ctrl = False, meta = True, shift = True, alt = False }
    , { key = "Enter", ctrl = False, meta = False, shift = False, alt = True }
    ]


isUnhandled : Result String a -> Bool
isUnhandled result =
    case result of
        Ok _ ->
            False

        Err _ ->
            True


paste : List (Grid.Attribute String Line Grid.Msg) -> String -> Grid.State String -> Result String (Grid.State String)
paste attrs text state =
    Grid.view identity attrs state
        |> Query.fromHtml
        |> Query.find [ S.class "klar-data-grid__clipboard" ]
        |> Event.simulate
            (Event.custom "input"
                (Encode.object
                    [ ( "inputType", Encode.string "insertFromPaste" )
                    , ( "target", Encode.object [ ( "value", Encode.string text ) ] )
                    ]
                )
            )
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


texts : List (Grid.Attribute String Line Grid.Msg) -> Grid.State String -> List ( String, String )
texts attrs state =
    Grid.changes attrs state |> List.map (\c -> ( c.id, c.after.text ))


suite : Test
suite =
    describe "Klar.DataGrid in a journal entry"
        [ describe "a modified Enter is the page's"
            [ test "Mod+Enter, Mod+Shift+Enter and Alt+Enter on a cell send nothing and are not prevented" <|
                \_ ->
                    modifiedEnters
                        |> List.map (\k -> isUnhandled (sent attributes (cell "l2" "text") (key k) start))
                        |> Expect.equal (List.map (\_ -> True) modifiedEnters)
            , test "on a cell in a range too" <|
                \_ ->
                    on attributes (cell "l1" "text") Event.focus start
                        |> Result.andThen (on attributes (cell "l1" "text") (key { key = "ArrowDown", ctrl = False, meta = False, shift = True, alt = False }))
                        |> Result.map (\state -> List.map (\k -> isUnhandled (sent attributes (cell "l2" "text") (key k) state)) modifiedEnters)
                        |> Expect.equal (Ok (List.map (\_ -> True) modifiedEnters))
            , test "and in the text box of a cell being edited" <|
                \_ ->
                    typing "l2" "text" "Freight"
                        |> Result.map (\state -> List.map (\k -> isUnhandled (sent attributes (input "l2" "text") (key k) state)) modifiedEnters)
                        |> Expect.equal (Ok (List.map (\_ -> True) modifiedEnters))
            , test "plain Enter still edits and Shift+Enter is still taken" <|
                \_ ->
                    Expect.all
                        [ \_ -> on attributes (cell "l2" "text") (plain "Enter") start |> Result.map (Grid.editing Ids.string) |> Expect.equal (Ok (Just { row = "l2", column = Grid.columnId "text" }))
                        , \_ -> sent attributes (cell "l2" "text") (key { key = "Enter", ctrl = False, meta = False, shift = True, alt = False }) start |> isUnhandled |> Expect.equal False
                        ]
                        ()
            ]
        , describe "a save while a cell is being edited"
            [ test "changes holds the text typed so far, and the edit stays open" <|
                \_ ->
                    typing "l2" "text" "Freight"
                        |> Result.map (\state -> ( texts attributes state, Grid.editing Ids.string state ))
                        |> Expect.equal (Ok ( [ ( "l2", "Freight" ) ], Just { row = "l2", column = Grid.columnId "text" } ))
            , test "the column's rules read it as Enter would: problems and canSave" <|
                \_ ->
                    typing "l2" "amount" "12.505"
                        |> Result.map (\state -> ( Grid.problems attributes state |> List.map .typed, Grid.canSave attributes state, Grid.changes attributes state ))
                        |> Expect.equal (Ok ( [ "12.505" ], False, [] ))
            , test "changes before and after Enter are the same" <|
                \_ ->
                    let
                        open =
                            typing "l2" "amount" "12.50"
                    in
                    Result.map2 (\o committed -> ( Grid.changes attributes o, Grid.changes attributes committed ))
                        open
                        (open |> Result.andThen (commitWith attributes "l2" "amount"))
                        |> Result.map (\( a, b ) -> ( a == b, List.map .columns a ))
                        |> Expect.equal (Ok ( True, [ [ amount ] ] ))
            , test "after accept the open edit's text is the row's: Enter leaves nothing typed and no undo step" <|
                \_ ->
                    let
                        saved =
                            List.map
                                (\l ->
                                    if l.id == "l2" then
                                        { l | text = "Freight" }

                                    else
                                        l
                                )
                                lines

                        savedAttributes =
                            attributesIn Money.nok saved
                    in
                    typing "l2" "text" "Freight"
                        |> Result.map (Grid.accept savedAttributes)
                        |> Result.andThen
                            (\accepted ->
                                Result.map2
                                    (\entered escaped ->
                                        { open = Grid.editing Ids.string accepted /= Nothing
                                        , changes = texts savedAttributes accepted
                                        , undoAfterEnter = Grid.canUndo entered
                                        , changesAfterEscape = texts savedAttributes escaped
                                        }
                                    )
                                    (commitWith savedAttributes "l2" "text" accepted)
                                    (on savedAttributes (input "l2" "text") (plain "Escape") accepted)
                            )
                        |> Expect.equal (Ok { open = True, changes = [], undoAfterEnter = False, changesAfterEscape = [] })
            , test "text typed after the save started stays an edit after accept" <|
                \_ ->
                    typing "l2" "text" "Freight"
                        |> Result.andThen (on attributes (input "l2" "text") (Event.input "Freight in"))
                        |> Result.map (Grid.accept (attributesIn Money.nok (List.map (\l -> { l | text = "Freight" }) lines)))
                        |> Result.map (texts (attributesIn Money.nok (List.map (\l -> { l | text = "Freight" }) lines)))
                        |> Expect.equal (Ok [ ( "l2", "Freight in" ) ])
            ]
        , describe "a paste longer than the grid"
            [ test "the rows below the last are dropped; pasted again after rows are added, it is all there" <|
                \_ ->
                    let
                        more =
                            lines ++ [ { id = "l4", text = "", amount = Nothing } ]
                    in
                    on attributes (cell "l2" "text") Event.focus start
                        |> Result.andThen (paste attributes "a\nb\nc")
                        |> Result.andThen
                            (\once ->
                                paste (attributesIn Money.nok more) "a\nb\nc" once
                                    |> Result.map (\twice -> ( texts attributes once, texts (attributesIn Money.nok more) twice ))
                            )
                        |> Expect.equal (Ok ( [ ( "l2", "a" ), ( "l3", "b" ) ], [ ( "l2", "a" ), ( "l3", "b" ), ( "l4", "c" ) ] ))
            ]
        , describe "a money column whose currency follows the model"
            [ test "a typed amount is read in the column's currency of the moment, and the history stays" <|
                \_ ->
                    typing "l2" "amount" "12.50"
                        |> Result.andThen (commitWith attributes "l2" "amount")
                        |> Result.map
                            (\state ->
                                { nok = Grid.changes (attributesIn Money.nok lines) state |> List.map .after |> List.map .amount
                                , eur = Grid.changes (attributesIn Money.eur lines) state |> List.map .after |> List.map .amount
                                , undo = Grid.canUndo state
                                }
                            )
                        |> Expect.equal
                            (Ok
                                { nok = [ Money.fromMinor Money.nok 1250 ]
                                , eur = [ Money.fromMinor Money.eur 1250 ]
                                , undo = True
                                }
                            )
            , test "a text the new currency cannot hold is a problem, not rounded" <|
                \_ ->
                    typing "l2" "amount" "12.50"
                        |> Result.andThen (commitWith attributes "l2" "amount")
                        |> Result.map (\state -> ( Grid.problems (attributesIn Money.jpy lines) state |> List.map .typed, Grid.canSave (attributesIn Money.jpy lines) state ))
                        |> Expect.equal (Ok ( [ "12.50" ], False ))
            , test "undo after the currency changed takes the typed text back" <|
                \_ ->
                    typing "l2" "amount" "12.50"
                        |> Result.andThen (commitWith attributes "l2" "amount")
                        |> Result.map (Grid.undo >> Grid.changes (attributesIn Money.eur lines))
                        |> Expect.equal (Ok [])
            ]
        ]
