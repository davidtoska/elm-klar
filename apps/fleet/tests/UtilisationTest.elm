module UtilisationTest exposing (suite)

import Api.Utilisation as Utilisation
import Expect
import Json.Decode as D
import Klar.Money as Money
import Test exposing (Test, describe, test)


row : String -> String
row more =
    """{"key":"van","label":"van","routes":2,"stops":20,"kmX10":1000,"loadG":400000,"capacityG":1600000,"driveMin":150,"workMin":300,"shiftMin":0,"daysUsed":2,"daysOpen":8,""" ++ more ++ "}"


suite : Test
suite =
    describe "the utilisation report"
        [ test "amounts are Money to the øre, and the ratios come from the sums" <|
            \_ ->
                case D.decodeString Utilisation.decoder ("{\"summary\":" ++ row "\"costMinor\":14450302,\"costPerStopMinor\":26760" ++ ",\"rows\":[" ++ row "\"costMinor\":1,\"costPerStopMinor\":null" ++ "]}") of
                    Ok report ->
                        let
                            all =
                                [ report.summary ]
                        in
                        Expect.all
                            [ \_ -> Money.toMinor report.summary.cost |> Expect.equal 14450302
                            , \_ -> Maybe.map Money.toMinor report.summary.perStop |> Expect.equal (Just 26760)
                            , \_ -> List.map .perStop report.rows |> Expect.equal [ Nothing ]
                            , \_ ->
                                [ Utilisation.load all, Utilisation.stopsPerHour all, Utilisation.kmPerStop all, Utilisation.usedDays all, Utilisation.workShare all ]
                                    |> Expect.equal [ Just 0.25, Just 8, Just 5, Just 0.25, Nothing ]
                            ]
                            ()

                    Err e ->
                        Expect.fail (D.errorToString e)
        , test "an amount with decimals is refused" <|
            \_ ->
                D.decodeString Utilisation.decoder ("{\"summary\":" ++ row "\"costMinor\":10.5,\"costPerStopMinor\":null" ++ ",\"rows\":[]}")
                    |> Result.toMaybe
                    |> Expect.equal Nothing
        ]
