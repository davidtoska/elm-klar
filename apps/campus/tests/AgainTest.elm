module AgainTest exposing (suite)

{-| The record that comes with the refusal of a late save (campus-g2-1): the form goes on from it.
-}

import Api
import Api.Fees as Fees
import Expect
import Json.Decode as Decode
import Klar.Api as KlarApi
import Klar.Money as Money
import Klar.Remote as Remote
import Test exposing (Test, describe, test)


item : Fees.FeeItem
item =
    { id = 7, version = 1, code = "ACT", name = "Activity fee", kind = "activity", per = "term", active = True, yearLevel = Just 9, currency = Money.nok, amount = Money.zero Money.nok }


refusal : Int -> String -> Remote.Problem
refusal status body =
    case (KlarApi.get "/api/fee-items" Decode.value).read (KlarApi.Answered status body) of
        Err problem ->
            problem

        Ok _ ->
            Remote.problem Remote.network


now : String
now =
    current "conflict"


{-| What the server sends with a refusal, under a code.
-}
current : String -> String
current code =
    """{"code":\"""" ++ code ++ """","message":"Someone else changed this fee item first.","current":{"id":7,"version":4,"name":"Activities","amountMinor":183000,"active":false}}"""


suite : Test
suite =
    describe "A late save"
        [ test "a refused price goes on from the item as it is now, with what never changes kept" <|
            \_ ->
                Api.current (Fees.feeItemNow item) (refusal 409 now)
                    |> Expect.equal (Just { item | version = 4, name = "Activities", amount = Money.fromMinor Money.nok 183000 |> Maybe.withDefault item.amount, active = False })
        , test "another refusal has no record to go on from" <|
            \_ ->
                [ refusal 409 (current "hasScores"), refusal 422 now, refusal 409 """{"code":"conflict"}""" ]
                    |> List.filterMap (Api.current (Fees.feeItemNow item))
                    |> Expect.equal []
        ]
