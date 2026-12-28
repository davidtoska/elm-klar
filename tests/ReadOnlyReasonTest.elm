module ReadOnlyReasonTest exposing (suite)

{-| A read-only field with a reason: `readOnly` with the reason in `hint`. The
field is not disabled (it keeps the focus and is not dimmed), it says it is read
only, and its hint is drawn and named by `aria-describedby`, in TextInput, Select
and Switch alike.
-}

import Expect
import Html.Attributes as Attr
import Klar.Select as Select
import Klar.Switch as Switch
import Klar.TextInput as TextInput
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


reason : String
reason =
    "Orders refer to this code, so it cannot be changed."


aria : String -> String -> Selector.Selector
aria name value =
    Selector.attribute (Attr.attribute name value)


suite : Test
suite =
    describe "read only with a reason"
        [ test "TextInput: readonly, focusable, not dimmed, hint described" <|
            \_ ->
                TextInput.view
                    [ TextInput.id "code"
                    , TextInput.label "Code"
                    , TextInput.value "WH-1"
                    , TextInput.readOnly True
                    , TextInput.hint reason
                    ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.tag "input" ]
                            >> Query.has [ Selector.id "code", Selector.attribute (Attr.readonly True), Selector.disabled False, aria "aria-describedby" "code-hint" ]
                        , Query.find [ Selector.id "code-hint" ] >> Query.has [ Selector.text reason ]
                        , Query.hasNot [ Selector.class "klar-input--disabled" ]
                        ]
        , test "Select: aria-readonly, focusable, not dimmed, hint described" <|
            \_ ->
                Select.view identity
                    [ Select.label "Warehouse"
                    , Select.options [ Select.option "north" "North", Select.option "south" "South" ]
                    , Select.readOnly True
                    , Select.hint reason
                    ]
                    (Select.init "warehouse" |> Select.setValue (Just "north"))
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.id "warehouse" ]
                            >> Query.has [ aria "aria-readonly" "true", Selector.disabled False, aria "aria-describedby" "warehouse-hint" ]
                        , Query.find [ Selector.id "warehouse-hint" ] >> Query.has [ Selector.text reason ]
                        , Query.hasNot [ Selector.class "klar-input--disabled" ]
                        ]
        , test "Switch with onCheck: aria-readonly input, hint described" <|
            \_ ->
                Switch.view
                    [ Switch.id "active"
                    , Switch.label "Active"
                    , Switch.checked True
                    , Switch.readOnly True
                    , Switch.hint reason
                    , Switch.onCheck identity
                    ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.id "active" ]
                            >> Query.has [ aria "aria-readonly" "true", Selector.disabled False, aria "aria-describedby" "active-description" ]
                        , Query.find [ Selector.id "active-description" ] >> Query.has [ Selector.text reason ]
                        , Query.hasNot [ Selector.class "klar-switch--disabled" ]
                        ]
        , test "Switch without onCheck: the drawn track is described by the hint too" <|
            \_ ->
                Switch.view
                    [ Switch.id "active"
                    , Switch.label "Active"
                    , Switch.checked True
                    , Switch.readOnly True
                    , Switch.hint reason
                    ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.id "active" ]
                            >> Query.has [ Selector.tag "button", aria "aria-readonly" "true", aria "aria-describedby" "active-description" ]
                        , Query.find [ Selector.id "active-description" ] >> Query.has [ Selector.text reason ]
                        ]
        ]
