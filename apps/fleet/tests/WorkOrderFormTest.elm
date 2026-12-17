module WorkOrderFormTest exposing (suite)

import Expect
import Json.Decode as D
import Klar.Date as Date
import Klar.Money as Money
import Page.WorkOrderForm.Declaration as Declaration
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


suite : Test
suite =
    describe "work order form"
        [ test "a line total is quantity times price, rounded as the server rounds it" <|
            \_ ->
                Expect.equal
                    [ Declaration.lineTotal (Just 1.5) (Money.fromMinor Money.nok 95000)
                    , Declaration.lineTotal (Just 2) (Money.fromMinor Money.nok 15001)
                    , Declaration.lineTotal Nothing (Money.fromMinor Money.nok 100)
                    ]
                    [ 142500, 30002, 0 ]
        , test "the lines go to the server as rows with hundredths and minor units" <|
            \_ ->
                case Date.fromIso "2026-12-20" of
                    Nothing ->
                        Expect.fail "the date"

                    Just due ->
                        let
                            values =
                                { vehicle = Just 3
                                , kind = "repair"
                                , title = " Brakes "
                                , dueOn = due
                                , fromOn = Nothing
                                , toOn = Nothing
                                , workshop = Nothing
                                , note = Nothing
                                , lines = [ { description = "Pads", qty = 2.5, unit = Money.fromMinor Money.nok 15000 } ]
                                }
                        in
                        Declaration.encode (Just 4) values
                            |> D.decodeValue
                                (D.map3 (\t l v -> ( t, l, v ))
                                    (D.field "title" D.string)
                                    (D.at [ "lines" ] (D.list (D.map2 Tuple.pair (D.field "qtyX100" D.int) (D.field "unitMinor" D.int))))
                                    (D.field "version" D.int)
                                )
                            |> Expect.equal (Ok ( "Brakes", [ ( 250, 15000 ) ], 4 ))
        , test "the work order addresses parse and print" <|
            \_ ->
                let
                    parse path =
                        Url.fromString ("http://localhost" ++ path) |> Maybe.map Route.fromUrl
                in
                Expect.equal
                    [ parse "/work-orders/7", parse "/work-orders/new", parse "/work-orders/7/edit" ]
                    [ Just (WorkOrderShow 7), Just WorkOrderNew, Just (WorkOrderEdit 7) ]
        ]
