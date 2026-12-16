module SwitchIdTest exposing (suite)

{-| `Klar.Switch`: two switches with the same label share no DOM id unless their
hint and error texts are equal too, and an explicit `Switch.id` is always used.
-}

import Expect
import Html
import Html.Attributes as Attr
import Klar.Switch as Switch
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


aria : String -> String -> Selector.Selector
aria name value =
    Selector.attribute (Attr.attribute name value)


suite : Test
suite =
    describe "Switch ids"
        [ test "two switches with the same label and no hint put no id on the page" <|
            \_ ->
                Html.div []
                    [ Switch.view [ Switch.label "Active" ]
                    , Switch.view [ Switch.label "Active" ]
                    ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.id "klar-switch-active-label" ]
                    |> Query.count (Expect.equal 0)
        , test "without an id the label names the switch as an aria-label" <|
            \_ ->
                Switch.view [ Switch.label "Active" ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "input" ]
                    |> Query.has [ aria "aria-label" "Active" ]
        , test "an explicit id is used for the input and the parts" <|
            \_ ->
                Switch.view [ Switch.id "a", Switch.label "Active", Switch.hint "Note" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.tag "input" ] >> Query.has [ Selector.id "a", aria "aria-labelledby" "a-label", aria "aria-describedby" "a-description" ]
                        , Query.find [ Selector.id "a-label" ] >> Query.has [ Selector.text "Active" ]
                        ]
        ]
