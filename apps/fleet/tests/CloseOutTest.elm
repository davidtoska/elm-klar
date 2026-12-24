module CloseOutTest exposing (suite)

import Api.CloseOut as CloseOut
import Copy.CloseOut as Words
import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


checkJson : String
checkJson =
    "{\"at\":0,\"plate\":\"EL 10001\",\"odometerKm\":1200,\"items\":[\"lights\"],\"defects\":\"Brakes\",\"severity\":\"unsafe\",\"workOrderId\":9,\"workOrderNumber\":\"WO-02109\"}"


sheet : String -> String
sheet closeout =
    "{\"routeId\":1,\"code\":\"OSL-261213-01\",\"status\":\"out\",\"version\":3,\"plate\":\"EL 10001\",\"openStops\":0,\"startKm\":1200,\"plannedKm\":40,\"codExpectedMinor\":125000,"
        ++ "\"returns\":[{\"orderId\":5,\"orderNumber\":\"NF-1\",\"seq\":2,\"customer\":\"Apotek\",\"parcels\":3,\"reason\":\"nobodyHome\"}],\"check\":"
        ++ checkJson
        ++ ",\"closeout\":"
        ++ closeout
        ++ "}"


suite : Test
suite =
    describe "The vehicle check and the close-out"
        [ test "a route that is not closed out has its check, its returns and no close-out" <|
            \_ ->
                D.decodeString CloseOut.sheetDecoder (sheet "null")
                    |> Result.map (\s -> ( Maybe.andThen .workOrderId s.check, List.map .parcels s.returns, s.closed == Nothing ))
                    |> Expect.equal (Ok ( Just 9, [ 3 ], True ))
        , test "a closed-out route keeps both amounts" <|
            \_ ->
                D.decodeString CloseOut.sheetDecoder (sheet "{\"at\":0,\"odometerKm\":1248,\"codExpectedMinor\":125000,\"codHandedMinor\":120000,\"returnedParcels\":3,\"missingParcels\":0,\"note\":\"x\",\"closedBy\":\"Ola\"}")
                    |> Result.map (.closed >> Maybe.map (\c -> ( c.codExpectedMinor, c.codHandedMinor )))
                    |> Expect.equal (Ok (Just ( 125000, 120000 )))
        , test "every item of the check has a text of its own in both languages" <|
            \_ ->
                [ "lights", "tyres", "brakes", "mirrors", "fluids", "body", "loadSecuring", "safetyKit" ]
                    |> List.filter (\item -> Words.item Locale.nb item == item || Words.item Locale.default item == item || Words.item Locale.nb item == Words.item Locale.default item)
                    |> Expect.equal []
        , test "one parcel and several" <|
            \_ -> Expect.equal [ "1 parcel", "2 parcels" ] (List.map (Words.parcels Locale.default) [ 1, 2 ])
        ]
