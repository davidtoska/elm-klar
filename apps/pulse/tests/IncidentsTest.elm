module IncidentsTest exposing (suite)

import Api.Incidents as Incidents
import Copy.Incidents as Copy
import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


row : String
row =
    """{"number":1000,"title":"Card payments failing","severity":"sev1","status":"acknowledged","service":{"key":"payments","name":"Payments"},
"commander":{"id":3,"name":"Marcus Lindqvist"},"comms":null,"openedAt":1000,"ackedAt":2000,"ackedBy":{"id":4,"name":"Aisha Rahman"},
"mitigatedAt":null,"resolvedAt":null,"source":"alert","customerImpact":true,"escalationLevel":1,"nextEscalationAt":null,"episodeId":null,
"mergedInto":null,"serviceCount":2,"version":3"""


detail : String
detail =
    row ++ """,
"summary":"s","policy":null,"services":[{"key":"payments","name":"Payments"}],"alerts":[],
"pages":[{"id":1,"user":{"id":4,"name":"Aisha Rahman"},"level":1,"channel":"push","sentAt":1500,"ackedAt":null,"result":"delivered"}],
"suspectDeploy":null,"runbooks":[],"similar":[],"postmortemId":null,"eventCount":5}"""


suite : Test
suite =
    describe "Incidents"
        [ test "a detail reads, with the people and the times that may be null" <|
            \_ ->
                case D.decodeString Incidents.detailDecoder detail of
                    Ok d ->
                        Expect.equal ( 1000, Just "Marcus Lindqvist", 1 )
                            ( d.row.number, Maybe.map .name d.row.commander, List.length d.pages )

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "a page of events keeps the cursor of the next page" <|
            \_ ->
                D.decodeString Incidents.eventsDecoder """{"items":[{"id":9,"at":5,"kind":"note","actor":null,"body":"x","data":{},"isPublic":false}],"total":240,"hasMore":true,"nextBefore":9}"""
                    |> Result.map (\p -> ( List.length p.items, p.total, p.nextBefore ))
                    |> Expect.equal (Ok ( 1, 240, Just 9 ))
        , test "the last page has no cursor" <|
            \_ ->
                D.decodeString Incidents.eventsDecoder """{"items":[],"total":0,"hasMore":false,"nextBefore":null}"""
                    |> Result.map .nextBefore
                    |> Expect.equal (Ok Nothing)
        , test "a bulk answer lists what was done and what was skipped, with the reason" <|
            \_ ->
                D.decodeString Incidents.bulkDecoder """{"done":[1,2],"skipped":[{"number":3,"code":"alertStillFiring","reason":"Alerts are still firing."}]}"""
                    |> Result.map (\b -> ( b.done, List.map .reason b.skipped ))
                    |> Expect.equal (Ok ( [ 1, 2 ], [ "Alerts are still firing." ] ))
        , test "the bulk toast says how many were done and why the rest were skipped" <|
            \_ ->
                Expect.equal "12 resolved, 3 skipped: alerts still firing" (Copy.bulkResult Locale.en "resolve" 12 3 (Just "alerts still firing"))
        , test "an incident is written INC-number" <|
            \_ -> Expect.equal "INC-1000" (Copy.label 1000)
        ]
