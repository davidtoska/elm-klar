module ListKitTest exposing (suite)

import Expect
import Klar.DateRangePicker as DateRangePicker
import Klar.Settings as Settings
import Page.ListKit as ListKit
import Page.ReconcileLoad as ReconcileLoad
import Page.StatementKit as Kit
import Test exposing (Test, describe, test)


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
        ]


shown : ( String, String ) -> DateRangePicker.State
shown days =
    DateRangePicker.init "days" |> ListKit.showDays Settings.default days
