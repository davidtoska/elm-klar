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
        , describe "pulse-f3-2: a rule that is still being filled in asks no preview"
            (List.map
                (\( name, values ) ->
                    test name <|
                        \_ ->
                            Form.init AlertRuleForm.form
                                |> AlertRuleForm.fill values
                                |> AlertRuleForm.previewQuery
                                |> Expect.equal Nothing
                )
                [ ( "a second condition without a number", { sample | condition = Rule.allOf [ Rule.when "error_rate" Rule.GreaterThan [ "2" ], Rule.when "cpu" Rule.GreaterThan [] ] } )
                , ( "a group with nothing in it", { sample | condition = Rule.allOf [ Rule.when "error_rate" Rule.GreaterThan [ "2" ], Rule.allOf [] ] } )
                , ( "a condition without a number in a group", { sample | condition = Rule.allOf [ Rule.when "error_rate" Rule.GreaterThan [ "2" ], Rule.allOf [ Rule.when "cpu" Rule.GreaterThan [] ] ] } )
                , ( "a second service without a name", { sample | scope = Rule.allOf [ Rule.is "service" "payments", Rule.is "service" "" ] } )
                ]
            )
        , test "two conditions and a group that are filled in ask the preview" <|
            \_ ->
                Form.init AlertRuleForm.form
                    |> AlertRuleForm.fill { sample | condition = Rule.allOf [ Rule.when "error_rate" Rule.GreaterThan [ "2" ], Rule.allOf [ Rule.when "cpu" Rule.Between [ "10", "90" ] ] ] }
                    |> AlertRuleForm.previewQuery
                    |> Expect.notEqual Nothing
        ]
