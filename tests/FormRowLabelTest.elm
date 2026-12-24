module FormRowLabelTest exposing (suite)

{-| A field in a row of a form shows its own label. The row it is in ("Line 1, ") is
visually hidden text of the same label, so the accessible name, the summary and the
problems still say "Line 1, Price".
-}

import Expect
import Html
import Klar.Checkbox as Checkbox
import Klar.Form as Form
import Klar.Locale as Locale
import Klar.TextInput as TextInput
import Support.RowKinds as RowKinds
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "The label of a field in a row"
        [ describe "every control hides the row in front of its label"
            (List.map
                (\name ->
                    test name <|
                        \_ ->
                            RowKinds.view Locale.en identity (Form.init RowKinds.form)
                                |> Html.div []
                                |> Query.fromHtml
                                |> Query.findAll (labelled "Line 2, " name)
                                |> Query.count (Expect.atLeast 1)
                )
                RowKinds.names
            )
        , test "in the language of the form" <|
            \_ ->
                RowKinds.view Locale.nb identity (Form.init RowKinds.form)
                    |> Html.div []
                    |> Query.fromHtml
                    |> Query.findAll (labelled "Linje 1, " "Price")
                    |> Query.count (Expect.atLeast 1)
        , test "the mark between the two parts is never drawn" <|
            \_ ->
                RowKinds.view Locale.en identity (Form.init RowKinds.form)
                    |> Html.div []
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.containing [ Selector.text "\u{2063}" ] ]
        , test "the problems name the row" <|
            \_ ->
                Form.problems Locale.en RowKinds.form (Form.init RowKinds.form)
                    |> List.map .label
                    |> Expect.equal [ "Line 1, Text", "Line 2, Text" ]
        , test "a hidden label still names the row" <|
            \_ ->
                let
                    state =
                        Form.init RowKinds.form
                in
                Form.rowFields (Form.fields RowKinds.form).lines state
                    |> List.map (\row -> Form.textInput (Form.bind Locale.en identity RowKinds.form state) row.text [ TextInput.labelHidden ])
                    |> Html.div []
                    |> Query.fromHtml
                    |> Query.findAll (labelled "Line 2, " "Text")
                    |> Query.count (Expect.atLeast 1)
        , test "a label outside a row has no hidden part" <|
            \_ ->
                Html.div []
                    [ TextInput.view [ TextInput.id "a", TextInput.label "Name, first" ]
                    , Checkbox.view [ Checkbox.label "Agreed, twice" ]
                    ]
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.class "klar-sr-only" ]
        ]


{-| An element whose own children are the hidden row and the label.
-}
labelled : String -> String -> List Selector.Selector
labelled row name =
    [ Selector.containing [ Selector.class "klar-sr-only", Selector.exactText row ]
    , Selector.containing [ Selector.exactText name ]
    ]
