module RouteTest exposing (suite)

import Expect
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


parse : String -> Route
parse text =
    case Url.fromString ("http://localhost:8803" ++ text) of
        Just url ->
            Route.fromUrl url

        Nothing ->
            NotFound


suite : Test
suite =
    describe "Route"
        [ test "the root is the dashboard" <|
            \_ -> Expect.equal Dashboard (parse "/")
        , test "orders, vehicles and settings have their own paths" <|
            \_ -> Expect.equal [ Orders, Vehicles, Settings ] [ parse "/orders", parse "/vehicles", parse "/settings" ]
        , test "the query of a list does not change the route" <|
            \_ -> Expect.equal Orders (parse "/orders?status=failed&window=all&page=2")
        , test "an order and its delivery note have their own paths" <|
            \_ -> Expect.equal [ OrderShow 42, DeliveryNote 42, NotFound ] [ parse "/orders/42", parse "/print/delivery-note/42", parse "/orders/abc" ]
        , test "the routes list, a route and its run sheet have their own paths" <|
            \_ -> Expect.equal [ Routes, RouteShow 12, RunSheet 12, NotFound ] [ parse "/routes?violations=yes", parse "/routes/12", parse "/print/run-sheet/12", parse "/routes/abc" ]
        , test "an unknown path is not found" <|
            \_ -> Expect.equal NotFound (parse "/no-such-page")
        , test "toPath is the inverse of the parser" <|
            \_ ->
                [ Dashboard, Orders, OrderShow 7, OrderNew, OrderEdit 7, OrderDuplicate 7, DeliveryNote 7, Vehicles, MyRoute, MyStop 7, Settings ]
                    |> List.map (\route -> parse (Route.toPath route))
                    |> Expect.equal [ Dashboard, Orders, OrderShow 7, OrderNew, OrderEdit 7, OrderDuplicate 7, DeliveryNote 7, Vehicles, MyRoute, MyStop 7, Settings ]
        , test "the run sheet and a stop of it have their own paths, under one navigation key" <|
            \_ ->
                Expect.equal ( [ MyRoute, MyStop 31, NotFound ], [ "my-route", "my-route" ] )
                    ( [ parse "/my-route", parse "/my-route/stops/31", parse "/my-route/stops/x" ], List.map Route.key [ MyRoute, MyStop 31 ] )
        , test "the vehicle check and the close-out, the driver's and dispatch's, survive the round trip" <|
            \_ ->
                [ MyCheck, MyCloseOut, RouteCloseOut 12, RouteCheck 12 ]
                    |> List.map (\route -> ( parse (Route.toPath route), Route.key route ))
                    |> Expect.equal [ ( MyCheck, "my-route" ), ( MyCloseOut, "my-route" ), ( RouteCloseOut 12, "routes" ), ( RouteCheck 12, "routes" ) ]
        , test "the two reports have their own paths and navigation keys, and their query does not change the route" <|
            \_ ->
                Expect.equal ( [ ReportOnTime, ReportFailures, ReportOnTime ], [ "reports-on-time", "reports-failures" ] )
                    ( [ parse "/reports/on-time", parse "/reports/failures?group=area", parse (Route.toPath ReportOnTime ++ "?from=2026-12-01&to=2026-12-12&group=week") ]
                    , List.map Route.key [ ReportOnTime, ReportFailures ]
                    )
        , test "the leave guard's target keeps the query" <|
            \_ ->
                Url.fromString "http://localhost:8803/orders?status=failed"
                    |> Maybe.map Route.target
                    |> Expect.equal (Just "/orders?status=failed")
        , test "every route has its own navigation key" <|
            \_ ->
                [ Dashboard, Orders, Vehicles, Settings, NotFound ]
                    |> List.map Route.key
                    |> Expect.equal [ "dashboard", "orders", "vehicles", "settings", "not-found" ]
        ]
