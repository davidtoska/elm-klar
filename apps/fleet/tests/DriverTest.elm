module DriverTest exposing (suite)

import Api.Driver as Driver
import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)


stopJson : Int -> String -> String
stopJson id status =
    "{\"id\":"
        ++ String.fromInt id
        ++ ",\"routeId\":1,\"seq\":"
        ++ String.fromInt id
        ++ ",\"version\":1,\"status\":\""
        ++ status
        ++ "\",\"attempt\":1,\"orderId\":"
        ++ String.fromInt (id + 100)
        ++ ",\"orderNumber\":\"NF-1\",\"customer\":\"Apotek\",\"recipientName\":\"Hanne\",\"recipientPhone\":\"+47 400 00 000\",\"street\":\"Storgata 1\",\"postalCode\":\"0155\",\"city\":\"Oslo\""
        ++ ",\"accessNote\":\"\",\"instructions\":\"\",\"service\":\"delivery\",\"parcels\":2,\"weightG\":4000,\"cooled\":false,\"windowFromMin\":480,\"windowToMin\":600"
        ++ ",\"plannedArrivalAt\":0,\"etaAt\":1000,\"arrivedAt\":null,\"completedAt\":null,\"podRequired\":true,\"codeRequired\":true,\"codMinor\":125000"
        ++ ",\"failureReason\":\"\",\"recipientDone\":\"\",\"codCollectedMinor\":0,\"lateMin\":0,\"files\":[]}"


sheetJson : String
sheetJson =
    "{\"route\":{\"id\":1,\"code\":\"OSL-261213-01\",\"plannedOn\":\"2026-12-13\",\"status\":\"out\",\"version\":3,\"departsAt\":0,\"plate\":\"EL 10001\",\"stopsTotal\":2,\"stopsDone\":0,\"checkState\":\"ok\",\"closedOut\":false,\"problem\":\"\",\"changes\":[]},\"stops\":["
        ++ stopJson 1 "pending"
        ++ ","
        ++ stopJson 2 "pending"
        ++ "]}"


suite : Test
suite =
    describe "Api.Driver"
        [ test "the run sheet decodes, and the code is only a flag" <|
            \_ ->
                D.decodeString Driver.sheetDecoder sheetJson
                    |> Result.map (\sheet -> ( sheet.route.code, List.map .codeRequired sheet.stops, List.map .codMinor sheet.stops ))
                    |> Expect.equal (Ok ( "OSL-261213-01", [ True, True ], [ 125000, 125000 ] ))
        , test "a stop with a null arrival decodes as not arrived" <|
            \_ ->
                D.decodeString Driver.stopDecoder (stopJson 1 "pending")
                    |> Result.map (\stop -> ( stop.arrivedAt, stop.completedAt ))
                    |> Expect.equal (Ok ( Nothing, Nothing ))
        , test "a recorded stop replaces its old self and the count of recorded stops follows" <|
            \_ ->
                case ( D.decodeString Driver.sheetDecoder sheetJson, D.decodeString Driver.stopDecoder (stopJson 1 "delivered") ) of
                    ( Ok sheet, Ok stop ) ->
                        let
                            next =
                                Driver.replaceStop stop sheet
                        in
                        Expect.equal ( List.map .status next.stops, next.route.stopsDone ) ( [ "delivered", "pending" ], 1 )

                    _ ->
                        Expect.fail "the fixtures do not decode"
        , test "an arrived stop is not yet recorded" <|
            \_ ->
                case ( D.decodeString Driver.sheetDecoder sheetJson, D.decodeString Driver.stopDecoder (stopJson 2 "arrived") ) of
                    ( Ok sheet, Ok stop ) ->
                        Expect.equal 0 (Driver.replaceStop stop sheet).route.stopsDone

                    _ ->
                        Expect.fail "the fixtures do not decode"
        , test "the outcomes have the names the server takes" <|
            \_ ->
                List.map Driver.outcomeName [ Driver.Delivered, Driver.Partial, Driver.Failed ]
                    |> Expect.equal [ "delivered", "partial", "failed" ]
        ]
