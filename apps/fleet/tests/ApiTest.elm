module ApiTest exposing (suite)

import Api
import Dict
import Expect
import Json.Decode as D
import Klar.Form.Submission as Submission
import Klar.Table as Table
import Test exposing (Test, describe, test)


vehicleJson : String
vehicleJson =
    """{"id":9,"plate":"CT 30319","depotId":2,"depotName":"Bergen Harbour","kind":"reefer_truck","model":"Reefer truck 12 t","capacityG":5000000,"capacityL":25000,"minLicence":"C","cooled":true,"regulated":true,"rangeKm":null,"tailLift":true,"status":"in_service","odometerKm":231759,"nextDueOn":"2027-01-30","version":1,"updatedAt":1795302000000}"""


listJson : String -> String
listJson extra =
    """{"items":[""" ++ vehicleJson ++ """],"total":10,"page":1,"pageSize":25,"windowDays":""" ++ extra ++ "}"


query : Table.Query
query =
    { search = "", sort = [], filters = [], page = 1, pageSize = 25 }


suite : Test
suite =
    describe "Api"
        [ test "a list answer without windowFrom (a list that is not cut) decodes" <|
            \_ ->
                case D.decodeString (Api.pagedDecoder Api.vehicleDecoder) (listJson "0") of
                    Ok paged ->
                        Expect.equal ( 10, 0, Nothing ) ( paged.total, paged.windowDays, paged.windowFrom )

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "a cut list keeps windowDays and windowFrom" <|
            \_ ->
                case D.decodeString (Api.pagedDecoder Api.vehicleDecoder) (listJson "90,\"windowFrom\":\"2026-09-14\"") of
                    Ok paged ->
                        Expect.equal ( 90, Just "2026-09-14" ) ( paged.windowDays, paged.windowFrom )

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "a vehicle decodes with a nullable next service date" <|
            \_ ->
                case D.decodeString Api.vehicleDecoder vehicleJson of
                    Ok vehicle ->
                        Expect.equal ( "CT 30319", Just "2027-01-30", 5000000 ) ( vehicle.plate, vehicle.nextDueOn, vehicle.capacityG )

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "the export address has no paging" <|
            \_ ->
                Api.exportUrl "orders" query [ ( "status", "failed" ), ( "window", "all" ) ]
                    |> Expect.equal "/api/orders/export.csv?status=failed&window=all"
        , test "the export address carries the search and the sort with the server's names" <|
            \_ ->
                Api.exportUrl "vehicles" { query | search = " ab " } []
                    |> Expect.equal "/api/vehicles/export.csv?q=ab"
        , test "a rejected request with fields becomes a submission with those fields" <|
            \_ ->
                Api.submissionError { status = 422, code = "validation", message = "No", fields = Dict.fromList [ ( "email", "Use an address." ) ] }
                    |> Expect.equal (Submission.Rejected [ { field = "email", message = "Use an address." } ])
        ]
