module TableSelectionLimitTest exposing (suite)

{-| `Table.maxSelection`: a tick that would take the selection past the limit is
refused as a whole, whichever way it comes, and the refusal is said; at the limit
the other boxes are read only (not disabled), and the bar says why.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Table as Table
import Support.Ids as Ids
import Support.Orders as Orders exposing (ariaLabelled, checkedBox, keyDown, keyDownWith, press, render)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)
import Test.Runner


limited : List (Table.Attribute String Orders.Order Orders.Msg)
limited =
    [ Table.maxSelection 2, Table.rowLabel .customer ]


start : Table.State String
start =
    Table.init "orders"


pickRow : String -> Bool -> Table.State String -> Result String (Table.State String)
pickRow name value =
    press limited (ariaLabelled ("Select " ++ name)) (checkedBox value)


{-| Acme Supplies and Globex ticked: the limit of 2 is reached.
-}
full : Result String (Table.State String)
full =
    Ok start |> Result.andThen (pickRow "Acme Supplies" True) |> Result.andThen (pickRow "Globex" True)


ids : Result String (Table.State String) -> Result String (List String)
ids =
    Result.map (Table.selectedIds Ids.strings)


box : String -> List Selector
box name =
    ariaLabelled ("Select " ++ name)


readOnly : Selector
readOnly =
    Selector.attribute (Attr.attribute "aria-readonly" "true")


{-| The text of the live region that says the selection.
-}
said : Table.State String -> Query.Single Orders.Msg
said state =
    render limited state |> Query.fromHtml |> Query.find [ Selector.id "orders-selection-status" ]


limitSentence : Selector
limitSentence =
    Selector.text "At most 2 rows can be selected."


expectOk : (a -> Expect.Expectation) -> Result String a -> Expect.Expectation
expectOk expectation result =
    case result of
        Ok value ->
            expectation value

        Err problem ->
            Expect.fail problem


suite : Test
suite =
    describe "Table.maxSelection"
        [ test "it turns on selectable" <|
            \_ ->
                render [ Table.maxSelection 2 ] start
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "orders-select-page" ]
                    |> Query.has [ Selector.attribute (Attr.type_ "checkbox") ]
        , test "rows can be ticked up to the limit" <|
            \_ -> ids full |> Expect.equal (Ok [ "ORD-2001", "ORD-2002" ])
        , test "at the limit the box of a row that is not selected is read only, not disabled" <|
            \_ ->
                full
                    |> expectOk
                        (\state ->
                            render limited state
                                |> Query.fromHtml
                                |> Query.find (box "Initech")
                                |> Query.has [ readOnly, Selector.disabled False ]
                        )
        , test "the boxes of the selected rows stay as they are" <|
            \_ ->
                full
                    |> expectOk
                        (\state ->
                            render limited state
                                |> Query.fromHtml
                                |> Query.find (box "Globex")
                                |> Query.hasNot [ readOnly ]
                        )
        , test "below the limit no row box is read only" <|
            \_ ->
                render limited start
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "tbody" ]
                    |> Query.findAll [ readOnly ]
                    |> Query.count (Expect.equal 0)
        , test "a click on a read-only box changes nothing" <|
            \_ ->
                full
                    |> Result.andThen (press limited (box "Initech") Event.click)
                    |> ids
                    |> Expect.equal (Ok [ "ORD-2001", "ORD-2002" ])
        , test "and the live region says why" <|
            \_ ->
                full
                    |> Result.andThen (press limited (box "Initech") Event.click)
                    |> expectOk (\state -> said state |> Query.has [ Selector.text "2 selected", limitSentence ])
        , test "the sentence is not said before a tick is refused" <|
            \_ -> full |> expectOk (\state -> said state |> Query.hasNot [ limitSentence ])
        , test "at the limit the bar shows the sentence as a note" <|
            \_ ->
                full
                    |> expectOk
                        (\state ->
                            render limited state
                                |> Query.fromHtml
                                |> Query.find [ Selector.class "klar-table__bulk-prompt" ]
                                |> Query.has [ limitSentence ]
                        )
        , test "Space on a row at the limit is refused" <|
            \_ ->
                full
                    |> Result.andThen (press limited [ Selector.id (Orders.rowDomId 3) ] (keyDown (Orders.rowDomId 3) " "))
                    |> expectOk
                        (\state ->
                            Expect.all
                                [ \s -> Table.selectedIds Ids.strings s |> Expect.equal [ "ORD-2001", "ORD-2002" ]
                                , \s -> said s |> Query.has [ limitSentence ]
                                ]
                                state
                        )
        , test "Ctrl+A on a row is refused as a whole, not cut to the limit" <|
            \_ ->
                Ok start
                    |> Result.andThen (press limited [ Selector.id (Orders.rowDomId 0) ] (keyDownWith { shift = False, ctrl = True } (Orders.rowDomId 0) "a"))
                    |> ids
                    |> Expect.equal (Ok [])
        , test "the header checkbox is read only when ticking it would pass the limit" <|
            \_ ->
                render limited start
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "orders-select-page" ]
                    |> Query.has [ readOnly ]
        , test "and its click selects nothing and is said" <|
            \_ ->
                Ok start
                    |> Result.andThen (press limited [ Selector.id "orders-select-page" ] Event.click)
                    |> expectOk
                        (\state ->
                            Expect.all
                                [ \s -> Table.selectedIds Ids.strings s |> Expect.equal []
                                , \s -> said s |> Query.has [ limitSentence ]
                                ]
                                state
                        )
        , test "the header checkbox selects a page that fits" <|
            \_ ->
                Ok (Table.setPageSize 2 start)
                    |> Result.andThen (press limited [ Selector.id "orders-select-page" ] (checkedBox True))
                    |> ids
                    |> Expect.equal (Ok [ "ORD-2001", "ORD-2002" ])
        , test "deselecting works at the limit and frees the other rows' boxes" <|
            \_ ->
                full
                    |> Result.andThen (press limited (box "Initech") Event.click)
                    |> Result.andThen (pickRow "Globex" False)
                    |> expectOk
                        (\state ->
                            Expect.all
                                [ \s -> Table.selectedIds Ids.strings s |> Expect.equal [ "ORD-2001" ]
                                , \s -> said s |> Query.hasNot [ limitSentence ]
                                , \s -> render limited s |> Query.fromHtml |> Query.find [ Selector.tag "tbody" ] |> Query.findAll [ readOnly ] |> Query.count (Expect.equal 0)
                                ]
                                state
                        )
        , test "there is no Select all N matching with a limit" <|
            \_ ->
                Ok (Table.setPageSize 2 start)
                    |> Result.andThen (press [ Table.maxSelection 5, Table.rowLabel .customer ] [ Selector.id "orders-select-page" ] (checkedBox True))
                    |> expectOk
                        (\state ->
                            render [ Table.maxSelection 5, Table.rowLabel .customer ] state
                                |> Query.fromHtml
                                |> Query.hasNot [ Selector.text "Select all 8 matching" ]
                        )
        , test "without it the boxes never become read only" <|
            \_ ->
                Ok start
                    |> Result.andThen (press [ Table.selectable ] [ Selector.id "orders-select-page" ] (checkedBox True))
                    |> expectOk
                        (\state ->
                            render [ Table.selectable ] state
                                |> Query.fromHtml
                                |> Query.findAll [ readOnly ]
                                |> Query.count (Expect.equal 0)
                        )
        , test "a Shift+click range past the limit is refused, and the click is cancelled" <|
            \_ ->
                Ok start
                    |> Result.andThen (pickRow "Acme Supplies" True)
                    |> Result.andThen
                        (\state ->
                            render limited state
                                |> Query.fromHtml
                                |> Query.find [ Selector.class "klar-table__td--select", Selector.containing (box "Initech") ]
                                |> Event.simulate shiftClick
                                |> Expect.all
                                    [ Event.expectPreventDefault
                                    , \event ->
                                        case Event.toResult event of
                                            Ok msg ->
                                                Orders.applyMsg msg state
                                                    |> Expect.all
                                                        [ \s -> Table.selectedIds Ids.strings s |> Expect.equal [ "ORD-2001" ]
                                                        , \s -> said s |> Query.has [ limitSentence ]
                                                        ]

                                            Err problem ->
                                                Expect.fail problem
                                    ]
                                |> Ok
                        )
                    |> expectOk identity
        , test "a Shift+click range that fits is not cancelled" <|
            \_ ->
                Ok start
                    |> Result.andThen (pickRow "Acme Supplies" True)
                    |> expectOk
                        (\state ->
                            render limited state
                                |> Query.fromHtml
                                |> Query.find [ Selector.class "klar-table__td--select", Selector.containing (box "Globex") ]
                                |> Event.simulate shiftClick
                                |> Event.expectNotPreventDefault
                        )
        , test "the sentence goes with the selection it was refused against (clearSelection)" <|
            \_ ->
                full
                    |> Result.andThen (press limited (box "Initech") Event.click)
                    |> expectOk (\state -> said (Table.clearSelection state) |> Query.hasNot [ limitSentence ])
        , test "and when the app sets the selection" <|
            \_ ->
                full
                    |> Result.andThen (press limited (box "Initech") Event.click)
                    |> expectOk (\state -> said (Table.setSelectedIds Ids.strings [ "ORD-2003" ] state) |> Query.hasNot [ limitSentence ])
        , test "a second refusal changes the text, so it is announced again" <|
            \_ ->
                full
                    |> Result.andThen (press limited (box "Initech") Event.click)
                    |> Result.andThen
                        (\first ->
                            press limited (box "Initech") Event.click first
                                |> Result.map (\second -> ( liveText first, liveText second ))
                        )
                    |> expectOk (\( a, b ) -> Expect.notEqual a b)
        ]


shiftClick : ( String, Encode.Value )
shiftClick =
    Event.custom "click" (Encode.object [ ( "shiftKey", Encode.bool True ) ])


{-| The live region's text, through the selection it is drawn for.
-}
liveText : Table.State String -> String
liveText state =
    render limited state
        |> Query.fromHtml
        |> Query.find [ Selector.id "orders-selection-status" ]
        |> Query.has [ Selector.text "At most 2 rows can be selected.\u{00A0}" ]
        |> Test.Runner.getFailureReason
        |> (\failure ->
                if failure == Nothing then
                    "odd"

                else
                    "even"
           )
