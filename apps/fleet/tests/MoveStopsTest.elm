module MoveStopsTest exposing (suite)

import Api.Routes as Routes
import Expect
import Json.Encode as E
import Test exposing (Test, describe, test)
import Time
import Ui.MoveStops as MoveStops
import Ui.Proposal as Proposal


stop : Int -> String -> Routes.PlanStop
stop seq number =
    { seq = seq
    , orderId = seq
    , orderNumber = number
    , arrivalAt = Time.millisToPosix 0
    , slackMin = 0
    , lateMin = 0
    , loadG = 0
    }


suite : Test
suite =
    describe "Ui.MoveStops and Ui.Proposal"
        [ test "the preview names both routes and the moved orders" <|
            \_ ->
                MoveStops.previewPath 7 9 [ 3, 1 ]
                    |> Expect.equal "/api/routes/7/preview?moveTo=9&moved=3,1"
        , test "the split carries the version, the moved orders and the target" <|
            \_ ->
                MoveStops.splitBody 4 9 [ 3 ]
                    |> E.encode 0
                    |> Expect.equal "{\"version\":4,\"orderIds\":[3],\"toRouteId\":9}"
        , test "the diff text is one order number per line, in order" <|
            \_ ->
                Proposal.stopText [ stop 1 "NF-2", stop 2 "NF-1" ]
                    |> Expect.equal "NF-2\nNF-1"
        , test "no stops give no text" <|
            \_ -> Expect.equal "" (Proposal.stopText [])
        ]
