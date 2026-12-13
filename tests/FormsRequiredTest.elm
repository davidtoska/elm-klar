module FormsRequiredTest exposing (suite)

{-| The required mark is never a symbol alone:

  - a required group of checkboxes, which ARIA cannot mark required, says
    "(required)" in its legend for screen readers, in both languages;
  - `FormLayout.requiredNote` explains the `*` to sighted users, in both
    languages, and is hidden from screen readers (which hear "required" on
    each field).

-}

import Expect
import Html exposing (Html)
import Html.Attributes
import Klar.CheckboxGroup as CheckboxGroup
import Klar.Form.Layout as FormLayout
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Picked (List String)


group : List (CheckboxGroup.Attribute String Msg) -> Html Msg
group extra =
    CheckboxGroup.view
        ([ CheckboxGroup.label "Extras"
         , CheckboxGroup.id "extras"
         , CheckboxGroup.options [ CheckboxGroup.option "gift" "Gift wrap", CheckboxGroup.option "card" "Card" ]
         , CheckboxGroup.onChange Picked
         ]
            ++ extra
        )


legend : Html Msg -> Query.Single Msg
legend html =
    Query.fromHtml html |> Query.find [ Selector.tag "legend" ]


suite : Test
suite =
    describe "Required marks"
        [ describe "CheckboxGroup.required"
            [ test "the legend says (required) for screen readers" <|
                \_ ->
                    group [ CheckboxGroup.required ]
                        |> legend
                        |> Query.find [ Selector.class "klar-sr-only" ]
                        |> Query.has [ Selector.text " (required)" ]
            , test "in Norwegian with settings" <|
                \_ ->
                    group [ CheckboxGroup.required, CheckboxGroup.settings (Settings.withLocale Locale.nb Settings.default) ]
                        |> legend
                        |> Query.find [ Selector.class "klar-sr-only" ]
                        |> Query.has [ Selector.text " (må fylles ut)" ]
            , test "the visible star stays hidden from screen readers" <|
                \_ ->
                    group [ CheckboxGroup.required ]
                        |> legend
                        |> Query.find [ Selector.class "klar-field__required" ]
                        |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-hidden" "true") ]
            , test "an optional group has no hidden text" <|
                \_ ->
                    group []
                        |> legend
                        |> Query.findAll [ Selector.class "klar-sr-only" ]
                        |> Query.count (Expect.equal 0)
            ]
        , describe "FormLayout.requiredNote"
            [ test "explains the star in English by default" <|
                \_ ->
                    FormLayout.requiredNote []
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ Selector.text "Required fields are marked with" ]
                            , Query.find [ Selector.class "klar-field__required" ] >> Query.has [ Selector.text "*" ]
                            ]
            , test "in Norwegian with settings" <|
                \_ ->
                    FormLayout.requiredNote [ FormLayout.settings (Settings.withLocale Locale.nb Settings.default) ]
                        |> Query.fromHtml
                        |> Query.has [ Selector.text "Felt som må fylles ut, er merket med" ]
            , test "is hidden from screen readers" <|
                \_ ->
                    FormLayout.requiredNote []
                        |> Query.fromHtml
                        |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-hidden" "true") ]
            ]
        ]
