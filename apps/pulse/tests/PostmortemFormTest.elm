module PostmortemFormTest exposing (suite)

import Expect
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Check as Check
import Page.PostmortemForm as PostmortemForm
import Test exposing (Test, describe, test)


sample : PostmortemForm.Values
sample =
    { rootCause = "config"
    , body = "## Summary\n\nThe queue stopped."
    , items =
        List.filterMap
            (\( key, title, priority ) -> Date.fromParts 2026 12 30 |> Maybe.map (\due -> { key = key, title = title, owner = 5, due = due, priority = priority }))
            [ ( Just "12", "Alert on the queue age", "high" ), ( Just "13", "Write the runbook", "low" ) ]
    }


suite : Test
suite =
    describe "PostmortemForm"
        [ test "a document with two action items survives the form" <|
            \_ -> Check.roundTrip PostmortemForm.form PostmortemForm.fill sample |> Expect.equal (Ok sample)
        , test "an empty document is refused" <|
            \_ -> Form.init PostmortemForm.form |> Form.hasProblems PostmortemForm.form |> Expect.equal True
        ]
