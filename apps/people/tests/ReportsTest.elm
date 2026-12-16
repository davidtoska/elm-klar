module ReportsTest exposing (suite)

import Api.Reports as Reports
import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)


workforce : String
workforce =
    """{"from":"2025-01-01","to":"2026-12-01","by":"department",
"months":[{"month":"2026-12","headcount":118,"hires":2,"leavers":1,"voluntary":1,"involuntary":0,"turnover":8.5}],
"groups":[{"name":"Platform","headcount":12,"hires":1,"leavers":0,"voluntary":0,"turnover":0}],
"reasons":[{"reason":"resignation","count":1}],
"firstYear":{"leavers":1,"totalLeavers":4}}"""


absence : String
absence =
    """{"from":"2025-01-01","to":"2026-12-01",
"months":[{"month":"2026-12","sickC":250,"possibleC":10000,"rate":2.5}],
"heat":[{"weekday":1,"sickC":[100]}],
"rows":[{"department":"Platform","type":"sick","daysC":250,"people":2}],
"tiles":{"rate":2.5,"sickC":250,"possibleC":10000,"spells":2,"spellsPerPerson":0.02,"certified":1,"certificateShare":50}}"""


suite : Test
suite =
    describe "Reports"
        [ test "the workforce report decodes with its first-year numbers" <|
            \_ ->
                D.decodeString Reports.workforceDecoder workforce
                    |> Result.map (\r -> ( List.length r.months, r.firstYearLeavers, r.totalLeavers ))
                    |> Expect.equal (Ok ( 1, 1, 4 ))
        , test "the absence report decodes with the tiles" <|
            \_ ->
                D.decodeString Reports.absenceDecoder absence
                    |> Result.map (\r -> ( r.tiles.rate, r.tiles.spells, List.length r.rows ))
                    |> Expect.equal (Ok ( 2.5, 2, 1 ))
        , test "the paths carry the period only when one is chosen" <|
            \_ ->
                Expect.equal
                    [ "/api/reports/workforce?by=location", "/api/reports/workforce?from=2026-01-01&to=2026-06-30&by=department", "/api/reports/absence" ]
                    [ Reports.workforcePath Nothing "location"
                    , Reports.workforcePath (Just ( "2026-01-01", "2026-06-30" )) "department"
                    , Reports.absencePath Nothing
                    ]
        ]
