module TypedFieldTest exposing (suite)

{-| The wire encoding of the typed action controls: the strings a command sends are the
ones the server read before the controls existed (H11).
-}

import Expect
import Klar.Date as Date
import Klar.Money as Money
import Test exposing (Test, describe, test)
import Time
import Ui.TypedField as TypedField


suite : Test
suite =
    describe "Ui.TypedField wire encoding"
        [ test "money is integer minor units: NOK 2 000.50 is 200050, no amount is empty" <|
            \_ ->
                [ TypedField.money (Money.fromMajorAndMinor Money.nok 2000 50), TypedField.money Nothing ]
                    |> Expect.equal [ "200050", "" ]
        , test "a date is YYYY-MM-DD" <|
            \_ ->
                [ TypedField.date (Date.fromParts 2026 3 9), TypedField.date Nothing ]
                    |> Expect.equal [ "2026-03-09", "" ]
        , test "a quantity is a whole number of units" <|
            \_ ->
                [ TypedField.quantity (Just 12), TypedField.quantity (Just 3.6), TypedField.quantity Nothing ]
                    |> Expect.equal [ "12", "4", "" ]
        , test "an instant in the organisation's zone goes out as RFC 3339 in UTC" <|
            \_ ->
                Date.fromParts 2026 11 6
                    |> Maybe.map (\day -> TypedField.dateTime (Time.customZone 60 []) (Just { date = day, time = { hour = 9, minute = 0 } }))
                    |> Expect.equal (Just "2026-11-06T08:00:00.000Z")
        ]
