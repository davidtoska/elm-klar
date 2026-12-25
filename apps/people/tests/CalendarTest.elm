module CalendarTest exposing (suite)

import Api.Calendar as Calendar
import Expect
import Json.Decode as D
import Route
import Test exposing (Test, describe, test)
import Url


sample : String
sample =
    """{"from":"2026-07-01","to":"2026-07-31","scope":"department","total":2,
    "people":[{"id":1,"name":"Ada","departmentId":3,"departmentName":"Design","country":"NO"},{"id":2,"name":"Bo","departmentId":3,"departmentName":"Design","country":"NO"}],
    "absences":[{"requestId":0,"employeeId":2,"type":"","private":true,"startDate":"2026-07-06","endDate":"2026-07-07","status":"approved","open":false}],
    "holidays":[],"coverage":[{"departmentId":3,"name":"Design","days":["2026-07-06"]}]}"""


suite : Test
suite =
    describe "absence calendar"
        [ test "a private type that the viewer may not see has no type and no request" <|
            \_ ->
                D.decodeString Calendar.calendarDecoder sample
                    |> Result.map (\c -> List.map (\a -> ( a.kind, a.private, a.requestId )) c.absences)
                    |> Expect.equal (Ok [ ( "", True, 0 ) ])
        , test "an empty answer (null lists) decodes" <|
            \_ ->
                D.decodeString Calendar.calendarDecoder """{"from":"2026-07-01","to":"2026-07-31","scope":"team","total":0,"people":null,"absences":null,"holidays":null,"coverage":null}"""
                    |> Result.map (\c -> List.length c.people + List.length c.absences)
                    |> Expect.equal (Ok 0)
        , test "the path keeps the scope and the month" <|
            \_ ->
                Calendar.calendarPath { scope = "department", department = Just 12, month = Just ( "2026-08-01", "2026-08-31" ) }
                    |> Expect.equal "/api/leave/calendar?scope=department&department=12&from=2026-08-01&to=2026-08-31"
        , test "the path without a month leaves the month to the server" <|
            \_ ->
                Calendar.calendarPath { scope = "team", department = Nothing, month = Nothing }
                    |> Expect.equal "/api/leave/calendar?scope=team"
        , test "the route is /leave/calendar and parses back" <|
            \_ ->
                Url.fromString "http://localhost/leave/calendar?month=2027-02"
                    |> Maybe.map Route.parse
                    |> Expect.equal (Just Route.LeaveCalendar)
        ]
