module CustomerFormTest exposing (suite)

import Expect
import Klar.Form.Check as Check
import Klar.Locale as Locale
import Klar.Money as Money
import Page.CustomerForm as CustomerForm
import Test exposing (Test, describe, test)


{-| A different value in every field, so a swapped pair or a forgotten field shows.
-}
sample : CustomerForm.Values
sample =
    { title = "Fjordbyen Kontorsenter AS (synthetic)"
    , orgNumber = "923609016"
    , segment = Just "public"
    , email = Just "innkjop@example.test"
    , paymentTerms = Just 30
    , creditLimit = Money.fromMinor Money.nok 25000000
    , accountManager = Just "noor"
    , sites =
        [ { id = Just "site-01", name = "Hovedlager", address = Just "Kaigata 4", postcode = Just "5003", contact = Just "Ola Test", access = "Weekdays 07:00-15:00" }
        , { id = Nothing, name = "Filial nord", address = Nothing, postcode = Just "9008", contact = Nothing, access = "Mon-Sat 08:00-12:00" }
        ]
    }


suite : Test
suite =
    describe "the customer form (H10)"
        [ test "a customer survives the form" <|
            \_ -> Check.roundTrip (CustomerForm.form Locale.nb) CustomerForm.fill sample |> Expect.equal (Ok sample)
        , test "every field that can be hidden can be empty" <|
            \_ -> Check.failingWhenHidden (CustomerForm.form Locale.en) |> Expect.equal []
        ]
