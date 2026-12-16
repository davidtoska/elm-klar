module InvoiceEditorTest exposing (suite)

import Expect
import Klar.Form.Check as Check
import Page.InvoiceForm as InvoiceForm
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "the invoice editor form"
        [ test "a draft with two lines survives the form: every field and row comes back as it went in" <|
            \_ ->
                case InvoiceForm.sample of
                    Just sample ->
                        Check.roundTrip InvoiceForm.form InvoiceForm.fill sample |> Expect.equal (Ok sample)

                    Nothing ->
                        Expect.fail "the sample dates are not valid"
        , test "every field that can be hidden can be empty" <|
            \_ -> Check.failingWhenHidden InvoiceForm.form |> Expect.equal []
        ]
