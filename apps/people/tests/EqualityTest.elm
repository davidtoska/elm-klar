module EqualityTest exposing (suite)

import Api.Equality as Equality
import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Api.Equality"
        [ test "a withheld group decodes without a figure" <|
            \_ ->
                """{"year":2026,"years":[2026,2025],"asOf":"2026-06-10","company":"C","minimum":5,"groups":[
                    {"group":"1-2","withheld":true,"women":null,"men":null,"averagePercent":null,"medianPercent":null},
                    {"group":"3-4","withheld":false,"women":{"count":5,"averageMinor":100,"medianMinor":90,"partTime":20,"temporary":0,"parentalWeeks":null},"men":{"count":6,"averageMinor":110,"medianMinor":95,"partTime":0,"temporary":16.7,"parentalWeeks":9.5},"averagePercent":90.9,"medianPercent":94.7}]}"""
                    |> D.decodeString Equality.decoder
                    |> Result.map (.groups >> List.map (\g -> ( g.withheld, Maybe.map .count g.women, Maybe.andThen .parentalWeeks g.men )))
                    |> Expect.equal (Ok [ ( True, Nothing, Nothing ), ( False, Just 5, Just 9.5 ) ])
        , test "the year is in the addresses" <|
            \_ -> Expect.equal ( "/api/reports/equality", "/api/reports/equality/export.csv?year=2025" ) ( Equality.path Nothing, Equality.exportPath 2025 )
        ]
