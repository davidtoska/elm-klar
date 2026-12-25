module DrillTest exposing (suite)

import Copy.Bulk as Words
import Expect
import Klar.Locale as Locale
import Page.ReportFailures as Report
import Test exposing (Test, describe, test)


frame : { from : String, to : String, depot : Int, group : String }
frame =
    { from = "2026-11-17", to = "2026-12-16", depot = 0, group = "area" }


suite : Test
suite =
    describe "The drill-down of the failure report"
        [ test "a cell names its area and its weekday" <|
            \_ ->
                List.map (Report.drillPath frame [ 3, 7 ]) [ 4, 6 ]
                    |> Expect.equal
                        [ Just "/orders?failedOn=3%2C4%2C2026-11-17%2C2026-12-16"
                        , Just "/orders?failedOn=7%2C0%2C2026-11-17%2C2026-12-16"
                        ]
        , test "the depot of the report follows" <|
            \_ ->
                Report.drillPath { frame | depot = 2 } [ 3 ] 0
                    |> Expect.equal (Just "/orders?failedOn=3%2C0%2C2026-11-17%2C2026-12-16&depot=2")
        , test "a cell outside the grid opens nothing" <|
            \_ -> Expect.equal Nothing (Report.drillPath frame [ 3 ] 6)
        , test "the chip says what the list shows" <|
            \_ ->
                Words.chipFailedOn Locale.en { area = "Oslo øst", weekday = 4, from = "17 Nov 2026", to = "16 Dec 2026" }
                    |> Expect.equal "Failed attempt in Oslo øst on Fridays, 17 Nov 2026 - 16 Dec 2026"
        ]
