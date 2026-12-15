module AccountFormTest exposing (suite)

import Expect
import Klar.Form as Form
import Klar.Form.Check as Check
import Page.AccountForm as AccountForm
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "the account form"
        [ test "a record survives the form: every field comes back as it went in" <|
            \_ -> Check.roundTrip AccountForm.form AccountForm.fill AccountForm.sample |> Expect.equal (Ok AccountForm.sample)
        , test "every field that can be hidden can be empty" <|
            \_ -> Check.failingWhenHidden AccountForm.form |> Expect.equal []
        , test "a new account starts clean" <|
            \_ -> Form.isDirty AccountForm.blank |> Expect.equal False
        ]
