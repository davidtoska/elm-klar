module SupplierFormTest exposing (suite)

import Expect
import Klar.Form as Form
import Klar.Form.Check as Check
import Page.SupplierForm as SupplierForm
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "the supplier form"
        [ test "a record survives the form: every field comes back as it went in" <|
            \_ -> Check.roundTrip SupplierForm.form SupplierForm.fill SupplierForm.sample |> Expect.equal (Ok SupplierForm.sample)
        , test "every field that can be hidden can be empty" <|
            \_ -> Check.failingWhenHidden SupplierForm.form |> Expect.equal []
        , test "a new supplier starts clean" <|
            \_ -> Form.isDirty SupplierForm.blank |> Expect.equal False
        ]
