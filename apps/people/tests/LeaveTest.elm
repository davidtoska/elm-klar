module LeaveTest exposing (suite)

import Api.Leave as Leave
import Copy.Leave as C
import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Route
import Test exposing (Test, describe, test)
import Url


suite : Test
suite =
    describe "leave"
        [ describe "texts"
            [ test "centidays are days with up to two decimals" <|
                \_ ->
                    Expect.equal [ "12.5 days", "1 day", "0.25 days" ] (List.map (C.amount Locale.en) [ 1250, 100, 25 ])
            , test "Norwegian says dager" <|
                \_ -> Expect.equal "2 dager" (C.amount Locale.nb 200)
            , test "the English step labels are translated" <|
                \_ -> Expect.equal [ "Leder", "HR" ] (List.map (C.stepLabel Locale.nb) [ "Manager", "HR" ])
            , test "a work pattern is named" <|
                \_ ->
                    Expect.equal [ "Monday to Friday", "Monday to Wednesday", "Monday, Wednesday, Friday" ]
                        (List.map (C.weekdays Locale.en) [ "12345", "123", "135" ])
            ]
        , describe "decoders"
            [ test "a preview with a rule that refuses it" <|
                \_ ->
                    D.decodeString Leave.previewDecoder """{"fields":{"endDate":"No"},"amountC":0,"days":0,"workingDays":[],"holidays":[],"years":[],"projected":false,"teammates":[],"coverageDays":[],"approvers":[],"needsCertificate":false,"workDays":"12345","chain":"manager","status":"pending","open":false}"""
                        |> Result.map (\p -> ( p.projected, p.approvers ))
                        |> Expect.equal (Ok ( False, [] ))
            , test "a request page with a deputy step" <|
                \_ ->
                    D.decodeString Leave.detailDecoder detailJson
                        |> Result.map (\d -> List.map .status d.steps ++ List.concatMap (\s -> List.map .actingForName s.approvers) d.steps)
                        |> Expect.equal (Ok [ "inProgress", "waiting", "Henrik" ])
            ]
        , describe "addresses"
            [ test "the leave routes parse and print back" <|
                \_ ->
                    [ "/leave", "/leave/new", "/leave/requests/7", "/leave/requests/7/edit", "/people/3/leave" ]
                        |> List.map (\path -> Url.fromString ("http://x" ++ path) |> Maybe.map (Route.parse >> Route.href) |> Maybe.withDefault "")
                        |> Expect.equal [ "/leave", "/leave/new", "/leave/requests/7", "/leave/requests/7/edit", "/people/3/leave" ]
            ]
        ]


detailJson : String
detailJson =
    """{"request":{"id":7,"employeeId":3,"employeeName":"A","departmentName":"D","type":"vacation","startDate":"2027-05-17","endDate":"2027-05-21","halfStart":false,"halfEnd":false,"amountC":500,"days":5,"status":"pending","reason":"","needsCertificate":false,"version":1,"createdAt":1780000000000,"decidedByName":"","decidedAt":null,"decisionComment":"","open":false,"gradePercent":100,"registeredByName":"","canEdit":true,"canCancel":true,"canShorten":false},
"steps":[{"id":1,"position":1,"label":"Manager","quorum":"any","due":"2026-06-17","status":"inProgress","approvers":[{"employeeId":4,"name":"Astrid","decision":"pending","decidedAt":null,"comment":"","actingFor":5,"actingForName":"Henrik","override":false,"escalated":false}]},
{"id":2,"position":2,"label":"HR","quorum":"any","due":"2026-06-24","status":"waiting","approvers":[]}],
"flow":"pending","event":12,"comments":[],"trail":[],"canDecide":false,"canComment":true,"canRevoke":false,"questionAsked":false,"spell":null}"""
