module BillFormTest exposing (suite)

import Expect
import Klar.Form.Check as Check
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
        ]
