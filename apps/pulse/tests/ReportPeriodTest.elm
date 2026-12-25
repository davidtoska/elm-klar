module ReportPeriodTest exposing (suite)

import Expect
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Ui.Report as Report


asked : String -> String
asked query =
    Report.init "period" Settings.default query |> Report.withRange "/reports/reliability"


suite : Test
suite =
    describe "The period of a report's address"
        [ test "a period is asked for as the address has it" <|
            \_ -> asked "?from=2026-12-01&to=2026-12-10" |> Expect.equal "/reports/reliability?from=2026-12-01&to=2026-12-10"
        , test "one with the start after the end is the same period, in the order the picker shows it" <|
            \_ -> asked "?from=2026-12-10&to=2026-12-01" |> Expect.equal "/reports/reliability?from=2026-12-01&to=2026-12-10"
        , test "a day that is none goes to the server, which says so" <|
            \_ -> asked "?from=2026-13-10&to=2026-12-01" |> Expect.equal "/reports/reliability?from=2026-13-10&to=2026-12-01"
        ]
