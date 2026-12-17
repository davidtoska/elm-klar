module BudgetRejectedTest exposing (suite)

{-| `Budget.addLabel` names the add button; `Budget.rejected` keeps the server's
problems in the state, on the line they were given to, until that line is removed,
the field is edited or `setRows` loads new lines.
-}

import Expect
import Html exposing (Html)
import Html.Attributes exposing (attribute)
import Json.Encode as Encode
import Klar.Budget as Budget
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


line : String -> String -> Budget.Row
line description price =
    Budget.row [ ( "description", description ), ( "quantity", "1" ), ( "price", price ) ]


sheet : Budget.State
sheet =
    Budget.init "income" Money.nok
        |> Budget.setRows [ line "Consulting" "200", line "Licences" "50", line "Training" "100" ]


refusedPrice : Budget.State
refusedPrice =
    Budget.rejected [ { line = 1, column = "price", problem = "The price list is closed" } ] sheet


draw : Budget.State -> Html Budget.Msg
draw =
    Budget.view identity []


{-| Run the message a simulated event on the element with this id sends.
-}
send : String -> ( String, Encode.Value ) -> Budget.State -> Budget.State
send elementId event state =
    case draw state |> Query.fromHtml |> Query.find [ Selector.id elementId ] |> Event.simulate event |> Event.toResult of
        Ok msg ->
            Tuple.first (Budget.update msg state)

        Err _ ->
            state


hasText : String -> String -> Budget.State -> Expect.Expectation
hasText elementId text state =
    draw state |> Query.fromHtml |> Query.find [ Selector.id elementId ] |> Query.has [ Selector.text text ]


countText : String -> Budget.State -> Int -> Expect.Expectation
countText text state expected =
    draw state |> Query.fromHtml |> Query.findAll [ Selector.text text ] |> Query.count (Expect.equal expected)


suite : Test
suite =
    describe "Klar.Budget addLabel and rejected"
        [ test "the add button says Add cost by default, in both languages" <|
            \_ ->
                Expect.all
                    [ \s -> Budget.view identity [] s |> Query.fromHtml |> Query.find [ Selector.id "income-add" ] |> Query.has [ Selector.text "Add cost" ]
                    , \s -> Budget.view identity [ Budget.settings (Settings.withLocale Locale.nb Settings.default) ] s |> Query.fromHtml |> Query.find [ Selector.id "income-add" ] |> Query.has [ Selector.text "Legg til kostnad" ]
                    ]
                    sheet
        , test "addLabel replaces the add button's text" <|
            \_ ->
                Budget.view identity [ Budget.addLabel "Add income line" ] sheet
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "income-add" ]
                    |> Expect.all
                        [ Query.has [ Selector.text "Add income line" ]
                        , Query.hasNot [ Selector.text "Add cost" ]
                        ]
        , test "a rejected field is invalid and described by its own text" <|
            \_ ->
                draw refusedPrice
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.id "income-r1-c2" ]
                            >> Query.has
                                [ Selector.attribute (attribute "aria-invalid" "true")
                                , Selector.attribute (attribute "aria-describedby" "income-error-1 income-error-1-refused-0")
                                ]
                        , Query.find [ Selector.id "income-r1-c0" ] >> Query.has [ Selector.attribute (attribute "aria-invalid" "false"), Selector.attribute (attribute "aria-describedby" "income-error-1") ]
                        , Query.find [ Selector.id "income-r0-c2" ] >> Query.has [ Selector.attribute (attribute "aria-invalid" "false") ]
                        , Query.find [ Selector.id "income-error-1-refused-0" ] >> Query.has [ Selector.text "The price list is closed" ]
                        ]
        , test "the refusal stays with its line when an earlier line is removed" <|
            \_ ->
                refusedPrice
                    |> sendRemove 0
                    |> Expect.all
                        [ \s -> Budget.rows s |> List.map (Budget.cellValue "description") |> Expect.equal [ "Licences", "Training" ]
                        , hasText "income-error-1-refused-0" "The price list is closed"
                        , \s -> draw s |> Query.fromHtml |> Query.find [ Selector.id "income-r1-c2" ] |> Query.has [ Selector.attribute (attribute "aria-invalid" "true") ]
                        , \s -> draw s |> Query.fromHtml |> Query.find [ Selector.id "income-r2-c2" ] |> Query.has [ Selector.attribute (attribute "aria-invalid" "false") ]
                        ]
        , test "removing the refused line forgets the refusal" <|
            \_ -> countText "The price list is closed" (sendRemove 1 refusedPrice) 0
        , test "editing the refused field forgets it, editing another keeps it" <|
            \_ ->
                Expect.all
                    [ \s -> countText "The price list is closed" (send "income-r1-c2" (Event.input "60") s) 0
                    , \s -> countText "The price list is closed" (send "income-r1-c0" (Event.input "Licence") s) 1
                    ]
                    refusedPrice
        , test "setRows forgets every refusal" <|
            \_ -> countText "The price list is closed" (Budget.setRows [ line "A" "1", line "B" "2" ] refusedPrice) 0
        , test "a line outside the rows is skipped" <|
            \_ -> countText "Nowhere" (Budget.rejected [ { line = 7, column = "price", problem = "Nowhere" } ] sheet) 0
        , test "rejected lines do not block the grand total" <|
            \_ ->
                draw refusedPrice
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-budget__grand-total" ]
                    |> Query.has [ Selector.text "350" ]
        , test "the status line counts the lines that need attention, in both languages" <|
            \_ ->
                let
                    two =
                        Budget.rejected [ { line = 0, column = "other", problem = "Unknown account" } ] refusedPrice

                    note locale state =
                        Budget.view identity [ Budget.settings (Settings.withLocale locale Settings.default) ] state
                            |> Query.fromHtml
                            |> Query.find [ Selector.class "klar-budget__note" ]
                in
                Expect.all
                    [ \_ -> note Locale.en refusedPrice |> Query.has [ Selector.text "1 line needs attention", Selector.attribute (attribute "role" "status") ]
                    , \_ -> note Locale.nb refusedPrice |> Query.has [ Selector.text "1 linje må rettes" ]
                    , \_ -> note Locale.en two |> Query.has [ Selector.text "2 lines need attention" ]
                    , \_ -> note Locale.nb two |> Query.has [ Selector.text "2 linjer må rettes" ]
                    , \_ -> note Locale.en sheet |> Query.has [ Selector.text "3 lines · calculated automatically" ]
                    , \_ -> note Locale.nb (Budget.setRows [ line "A" "1" ] sheet) |> Query.has [ Selector.text "1 linje · beregnes automatisk" ]
                    ]
                    ()
        , test "a read-only sheet still shows the problem" <|
            \_ ->
                Budget.view identity [ Budget.readOnly True ] (Budget.rejected [ { line = 0, column = "other", problem = "Refused" } ] sheet)
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "income-error-0-refused-0" ]
                    |> Query.has [ Selector.text "Refused" ]
        ]


{-| Press the remove button of the line at this position.
-}
sendRemove : Int -> Budget.State -> Budget.State
sendRemove position state =
    case
        draw state
            |> Query.fromHtml
            |> Query.findAll [ Selector.class "klar-budget__remove" ]
            |> Query.index position
            |> Event.simulate Event.click
            |> Event.toResult
    of
        Ok msg ->
            Tuple.first (Budget.update msg state)

        Err _ ->
            state
