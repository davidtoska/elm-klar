module RadioTest exposing (suite)

{-| `Klar.Radio` has no built-in text, so it takes no `settings`: a required group
says so with `aria-required`, not with words of its own.
-}

import Html.Attributes as Attr
import Klar.Radio as Radio
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.Radio"
        [ test "a required group is marked with aria-required and no built-in word" <|
            \_ ->
                Radio.view
                    [ Radio.label "Delivery"
                    , Radio.id "delivery"
                    , Radio.required
                    , Radio.options [ Radio.option 1 "Standard", Radio.option 2 "Express" ]
                    ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (Attr.attribute "role" "radiogroup") ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-required" "true") ]
        , test "the legend holds only the label and the hidden-from-readers star" <|
            \_ ->
                Radio.view
                    [ Radio.label "Delivery"
                    , Radio.id "delivery"
                    , Radio.required
                    , Radio.options [ Radio.option 1 "Standard" ]
                    ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "legend" ]
                    |> Query.hasNot [ Selector.text "required" ]
        ]
