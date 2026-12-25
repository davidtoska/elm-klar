module SupplierFormTest exposing (suite)

import Expect
import Klar.Form as Form
import Klar.Form.Check as Check
import MergeCheck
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
        , test "ledger-f1-1: a conflict settles every field, so none of the other person's changes is lost" <|
            \_ ->
                [ Form.init SupplierForm.form, SupplierForm.blank ]
                    |> List.map (\before -> MergeCheck.takesAll { form = SupplierForm.form, fill = SupplierForm.fill, parts = SupplierForm.parts (\_ -> String.fromInt), before = before } SupplierForm.sample)
                    |> Expect.equal [ Ok SupplierForm.sample, Ok SupplierForm.sample ]
        ]
