module ReportFrameTest exposing (suite)

import Expect
import Test exposing (Test, describe, test)
import Ui.ReportFrame as Frame


suite : Test
suite =
    describe "Ui.ReportFrame"
        [ test "the query of a frame is the server's parameters" <|
            \_ ->
                Frame.query { from = "2026-12-01", to = "2026-12-12", depot = 2, group = "week" }
                    |> Expect.equal "from=2026-12-01&to=2026-12-12&depot=2&group=week"
        , test "no depot means all depots and leaves the parameter out" <|
            \_ ->
                Frame.query { from = "2026-12-01", to = "2026-12-12", depot = 0, group = "day" }
                    |> Expect.equal "from=2026-12-01&to=2026-12-12&group=day"
        ]
