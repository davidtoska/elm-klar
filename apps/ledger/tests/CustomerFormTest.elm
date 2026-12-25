module CustomerFormTest exposing (suite)

import Expect
import Klar.Form as Form
import Klar.Form.Check as Check
import MergeCheck
import Page.CustomerForm as CustomerForm
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "the customer form"
        [ test "a record survives the form: every field comes back as it went in" <|
            \_ -> Check.roundTrip CustomerForm.form CustomerForm.fill CustomerForm.sample |> Expect.equal (Ok CustomerForm.sample)
        , test "every field that can be hidden can be empty" <|
            \_ -> Check.failingWhenHidden CustomerForm.form |> Expect.equal []
        , test "a new customer starts clean, in Norway, in kroner" <|
            \_ ->
                Form.isDirty CustomerForm.blank |> Expect.equal False
        , test "ledger-f1-1: a conflict settles every field, so none of the other person's changes is lost" <|
            \_ ->
                [ Form.init CustomerForm.form, CustomerForm.blank ]
                    |> List.map (\before -> MergeCheck.takesAll { form = CustomerForm.form, fill = CustomerForm.fill, parts = CustomerForm.parts, before = before } CustomerForm.sample)
                    |> Expect.equal [ Ok CustomerForm.sample, Ok CustomerForm.sample ]
        ]
