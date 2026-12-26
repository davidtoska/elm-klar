module PayTest exposing (suite)

import Api exposing (Failure)
import Api.Employee
import Api.Pay as Pay
import Dict
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Locale as Locale
import Klar.Money as Money
import Test exposing (Test, describe, test)


person : String
person =
    """{"id":7,"number":"E7","name":"Ida Hov","title":"Engineer","departmentName":"Platform","jobFamily":"engineering","level":4,
    "salaryMinor":65000000,"currency":"SEK","bandMinMinor":50000000,"bandMidMinor":60000000,"bandMaxMinor":72000000,
    "compaPermille":1083,"outsideBand":false,"lastChange":"2026-05-01"}"""


failure : List ( String, String ) -> Failure
failure fields =
    { status = 409, code = "conflict", message = "m", fields = Dict.fromList fields, current = "" }


suite : Test
suite =
    describe "Pay"
        [ test "a person's salary is Money in the person's own currency" <|
            \_ ->
                D.decodeString Pay.peopleDecoder ("""{"items":[""" ++ person ++ """],"total":1,"page":1,"pageSize":25,"totals":[{"currency":"SEK","count":1,"salaryMinor":65000000}]}""")
                    |> Result.map (\( answer, totals ) -> ( List.map (.salary >> Money.currencyOf >> Money.currencyCode) answer.rows, List.map (.amount >> Money.toMinor) totals ))
                    |> Expect.equal (Ok ( [ "SEK" ], [ 65000000 ] ))
        , test "compa-ratio shows one decimal, and a dash without a band" <|
            \_ ->
                case D.decodeString Pay.peopleDecoder ("""{"items":[""" ++ person ++ """],"total":1,"totals":[]}""") of
                    Ok ( answer, _ ) ->
                        case answer.rows of
                            p :: _ ->
                                Expect.equal [ "108.3 %", "108,3 %", "-" ] [ Pay.compaText Locale.en p, Pay.compaText Locale.nb p, Pay.compaText Locale.en { p | hasBand = False } ]

                            [] ->
                                Expect.fail "no row"

                    Err e ->
                        Expect.fail (D.errorToString e)
        , test "the bands of one currency carry exact amounts and versions" <|
            \_ ->
                D.decodeString Pay.bandsDecoder """{"currency":"NOK","currencies":["NOK","SEK"],"editable":true,"rows":[{"id":3,"jobFamily":"design","level":2,"minMinor":100,"midMinor":200,"maxMinor":300,"version":4}]}"""
                    |> Result.map (\b -> List.map (\r -> ( r.id, r.version, Maybe.map Money.toMinor r.mid )) b.rows)
                    |> Expect.equal (Ok [ ( 3, 4, Just 200 ) ])
        , test "the save body names the id, the three amounts and the version read" <|
            \_ ->
                case D.decodeString Pay.bandsDecoder """{"currency":"NOK","currencies":["NOK"],"editable":true,"rows":[{"id":3,"jobFamily":"design","level":2,"minMinor":100,"midMinor":200,"maxMinor":300,"version":4}]}""" of
                    Ok bands ->
                        Pay.bandsBody "NOK" (\_ -> 9) bands.rows
                            |> E.encode 0
                            |> Expect.equal """{"currency":"NOK","rows":[{"id":3,"minMinor":100,"midMinor":200,"maxMinor":300,"version":9}]}"""

                    Err e ->
                        Expect.fail (D.errorToString e)
        , test "a 409 carries the stale rows with the version they have now, a 422 none" <|
            \_ ->
                let
                    refused =
                        failure []

                    stale =
                        { refused | current = """{"rows":[{"id":3,"jobFamily":"design","level":2,"minMinor":100,"midMinor":250,"maxMinor":300,"version":5}]}""" }

                    read =
                        Api.current (Pay.bandsSavedDecoder "NOK") >> Maybe.map (List.map (\r -> ( r.id, Maybe.map Money.toMinor r.mid, r.version )))
                in
                ( read stale, read { stale | status = 422, code = "validation" } )
                    |> Expect.equal ( Just [ ( 3, Just 250, 5 ) ], Nothing )
        , test "a 422 names cells by place and column" <|
            \_ ->
                Pay.problemsOf (failure [ ( "rows.1.mid", "too high" ), ( "currency", "x" ) ])
                    |> Expect.equal [ ( 1, "mid", "too high" ) ]
        , test "the cells come in the order of the grid, so the first is where the focus goes" <|
            \_ ->
                Pay.problemsOf (failure [ ( "rows.10.min", "c" ), ( "rows.2.max", "b" ), ( "rows.2.min", "a" ) ])
                    |> Expect.equal [ ( 2, "min", "a" ), ( 2, "max", "b" ), ( 10, "min", "c" ) ]
        , test "the record's band is optional and absent for a viewer without the pay group" <|
            \_ ->
                D.decodeString Api.Employee.recordsDecoder """{"employeeId":1,"job":[]}"""
                    |> Result.map (\r -> ( r.pay, r.band ))
                    |> Expect.equal (Ok ( Nothing, Nothing ))
        ]
