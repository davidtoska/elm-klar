module SupplierFormTest exposing (suite)

import Expect
import Klar.Form.Check as Check
import Page.SupplierForm as SupplierForm
import Test exposing (Test, describe, test)


sample : SupplierForm.Values
sample =
    { title = "Fjord Components", currency = "EUR", leadDays = 9, minOrder = 20, contact = Just "Ada", email = Just "ada@fjord.example", phone = Just "+47 22 00 00 00" }


suite : Test
suite =
    describe "the supplier form (H30)"
        [ test "a supplier survives the form" <|
            \_ -> Check.roundTrip SupplierForm.form SupplierForm.fill sample |> Expect.equal (Ok sample)
        , test "every field that can be hidden can be empty" <|
            \_ -> Check.failingWhenHidden SupplierForm.form |> Expect.equal []
        ]
