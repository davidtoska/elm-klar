module BillFormTest exposing (suite)

import Expect
import Klar.Form as Form
import Klar.Form.Check as Check
import MergeCheck
import Page.BillForm as BillForm
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "the bill form"
        [ test "a record survives the form: every field and both lines come back as they went in" <|
            \_ ->
                case BillForm.sample of
                    Just sample ->
                        Check.roundTrip BillForm.form BillForm.fill sample |> Expect.equal (Ok sample)

                    Nothing ->
                        Expect.fail "the sample dates are valid"
        , test "ledger-f1-1: a conflict settles every field, so none of the other person's changes is lost" <|
            \_ ->
                case BillForm.sample of
                    Just sample ->
                        MergeCheck.takesAll
                            { form = BillForm.form, fill = BillForm.fill, parts = BillForm.parts { supplier = String.fromInt, account = String.fromInt }, before = Form.init BillForm.form }
                            sample
                            |> Expect.equal (Ok sample)

                    Nothing ->
                        Expect.fail "the sample dates are valid"
        ]
