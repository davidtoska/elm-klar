module ListKitTest exposing (suite)

import Expect
import Klar.DateRangePicker as DateRangePicker
import Klar.Settings as Settings
import Page.ListKit as ListKit
import Page.ReconcileLoad as ReconcileLoad
import Page.StatementKit as Kit
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "filters and their addresses"
        [ test "ledger-g1-1: one day of a period stands alone, in the field and in the address" <|
            \_ ->
                [ ( "2026-11-01", "" ), ( "", "2026-11-30" ), ( "2026-11-01", "2026-11-30" ), ( "", "" ) ]
                    |> List.map (shown >> ListKit.daysOf)
                    |> Expect.equal [ ( "2026-11-01", "" ), ( "", "2026-11-30" ), ( "2026-11-01", "2026-11-30" ), ( "", "" ) ]
        , test "ledger-g1-1: the address coming back leaves what is typed in the other field" <|
            \_ ->
                shown ( "2026-11-01", "" )
                    |> DateRangePicker.setText { from = "2026-11-01", to = "2026-11-" }
                    |> ListKit.showDays Settings.default ( "2026-11-01", "" )
                    |> DateRangePicker.text
                    |> .to
                    |> Expect.equal "2026-11-"
        , test "other days in the address replace those of the field" <|
            \_ ->
                shown ( "2026-11-01", "2026-11-30" )
                    |> ListKit.showDays Settings.default ( "", "" )
                    |> ListKit.daysOf
                    |> Expect.equal ( "", "" )
        , test "a period filters when its days are new, and never while the field refuses it" <|
            \_ ->
                [ ( ( "", "" ), ( "2026-11-01", "" ) )
                , ( ( "2026-11-01", "" ), ( "2026-11-01", "" ) )
                , ( ( "", "2026-10-31" ), ( "2026-12-01", "2026-10-31" ) )
                ]
                    |> List.map (\( now, field ) -> ListKit.newDays now (shown field))
                    |> Expect.equal [ Just ( "2026-11-01", "" ), Nothing, Nothing ]
        , test "the answer of a report does not empty a period that is half typed" <|
            \_ ->
                shown ( "2026-11-01", "" )
                    |> Kit.showRange "2026-01-01" "2026-12-13"
                    |> ListKit.daysOf
                    |> Expect.equal ( "2026-11-01", "" )
        , test "ledger-g1-2: the lines of the workbench are read from the address that names them" <|
            \_ ->
                [ "open", "matched", "ignored" ]
                    |> List.map (ReconcileLoad.address 1 >> String.split "?" >> List.drop 1 >> String.join "" >> ReconcileLoad.statusOf)
                    |> Expect.equal [ "open", "matched", "ignored" ]
        , test "ledger-g1-2: a value the page does not know is its first choice" <|
            \_ ->
                [ "status=nonsense", "", "status=" ]
                    |> List.map ReconcileLoad.statusOf
                    |> Expect.equal [ "open", "open", "open" ]
        , test "ledger-g2-2: a period turned around filters nothing, also at the first key that repairs it" <|
            \_ ->
                let
                    now =
                        ( "2026-02-01", "2026-02-28" )

                    turned =
                        shown ( "2026-02-01", "2026-02-28" ) |> typed "from" "2026-10-01"
                in
                [ turned, typed "to" "2" turned, typed "to" "2026-10-31" turned ]
                    |> List.map (ListKit.newDays now)
                    |> Expect.equal [ Nothing, Nothing, Just ( "2026-10-01", "2026-10-31" ) ]
        , test "ledger-g2-1: the period on the screen is not new, and a key in it is not either" <|
            \_ ->
                let
                    whole =
                        shown ( "2026-01-01", "2026-12-25" )
                in
                [ whole, typed "from" "2" whole, typed "from" "2026-10-01" whole ]
                    |> List.map (ListKit.newPeriod ( "2026-01-01", "2026-12-25" ))
                    |> Expect.equal [ Nothing, Nothing, Just ( "2026-10-01", "2026-12-25" ) ]
        , test "one day filters a list, and a report waits for the other" <|
            \_ ->
                let
                    alone =
                        shown ( "2026-10-01", "" )
                in
                ( ListKit.newDays ( "", "" ) alone, ListKit.newPeriod ( "", "" ) alone )
                    |> Expect.equal ( Just ( "2026-10-01", "" ), Nothing )
        ]


{-| Types into one of the two fields, as the browser reports it.
-}
typed : String -> String -> DateRangePicker.State -> DateRangePicker.State
typed side text range =
    case
        DateRangePicker.view identity [ DateRangePicker.label "Period" ] range
            |> Query.fromHtml
            |> Query.find [ Selector.id ("days-" ++ side) ]
            |> Event.simulate (Event.input text)
            |> Event.toResult
    of
        Ok msg ->
            DateRangePicker.update msg range |> Tuple.first

        Err _ ->
            DateRangePicker.clear range


shown : ( String, String ) -> DateRangePicker.State
shown days =
    DateRangePicker.init "days" |> ListKit.showDays Settings.default days
