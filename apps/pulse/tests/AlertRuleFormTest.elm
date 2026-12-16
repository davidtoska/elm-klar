module AlertRuleFormTest exposing (suite)

import Expect
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Rule as Rule
import Page.AlertRuleForm.Declaration as AlertRuleForm
import Test exposing (Test, describe, test)


sample : AlertRuleForm.Values
sample =
    { name = "Payments error rate"
    , team = "payments"
    , level = "critical"
    , description = Just "Errors on the payment path."
    , scope = Rule.allOf [ Rule.is "service" "payments" ]
    , condition = Rule.allOf [ Rule.when "error_rate" Rule.GreaterThan [ "2" ] ]
    , agg = "max"
    , window = 15
    , forMinutes = 3
    , recoverMinutes = 10
    , action = "page"
    , severity = Just "sev2"
    , runbook = Just "1. Check the provider status."
    }


suite : Test
suite =
    describe "AlertRuleForm"
        [ test "a rule survives the form (fill, then read back)" <|
            \_ -> Check.roundTrip AlertRuleForm.form AlertRuleForm.fill sample |> Expect.equal (Ok sample)
        , test "a rule that does not page has no severity" <|
            \_ ->
                Check.roundTrip AlertRuleForm.form AlertRuleForm.fill { sample | action = "notify", severity = Nothing }
                    |> Expect.equal (Ok { sample | action = "notify", severity = Nothing })
        , test "the severity, hidden unless the rule pages, can be empty" <|
            \_ -> Check.failingWhenHidden AlertRuleForm.form |> Expect.equal []
        , test "an empty form is not a rule" <|
            \_ -> Form.init AlertRuleForm.form |> Form.hasProblems AlertRuleForm.form |> Expect.equal True
        , test "an empty form asks no preview" <|
            \_ -> Form.init AlertRuleForm.form |> AlertRuleForm.previewQuery |> Expect.equal Nothing
        , test "a filled form asks the preview with its numbers" <|
            \_ ->
                Form.init AlertRuleForm.form
                    |> AlertRuleForm.fill sample
                    |> AlertRuleForm.previewQuery
                    |> Maybe.map (\q -> ( q.agg, q.windowMinutes, ( q.forMinutes, q.recoverMinutes ) ))
                    |> Expect.equal (Just ( "max", 15, ( 3, 10 ) ))
        , test "a condition without a number asks no preview" <|
            \_ ->
                Form.init AlertRuleForm.form
                    |> AlertRuleForm.fill { sample | condition = Rule.allOf [ Rule.when "error_rate" Rule.GreaterThan [] ] }
                    |> AlertRuleForm.previewQuery
                    |> Expect.equal Nothing
        ]
