module TextInputAdornmentTest exposing (suite)

{-| `Klar.TextInput`: a text before or after the value (`https://`, `kg`) is part
of what the value means, so the input names it in `aria-describedby`; an icon is
decoration and is not named.
-}

import Expect
import Html.Attributes as Attr
import Klar.Icon as Icon
import Klar.TextInput as TextInput
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


describedBy : String -> Selector.Selector
describedBy ids =
    Selector.attribute (Attr.attribute "aria-describedby" ids)


suite : Test
suite =
    describe "TextInput prefix and suffix text"
        [ test "the input is described by its prefix and suffix texts" <|
            \_ ->
                TextInput.view [ TextInput.id "weight", TextInput.prefixText "approx.", TextInput.suffixText "kg" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.tag "input" ] >> Query.has [ describedBy "weight-prefix weight-suffix" ]
                        , Query.find [ Selector.id "weight-prefix" ] >> Query.has [ Selector.text "approx." ]
                        , Query.find [ Selector.id "weight-suffix" ] >> Query.has [ Selector.text "kg" ]
                        ]
        , test "the hint and the error come first, then the texts, then the counter" <|
            \_ ->
                TextInput.view [ TextInput.id "site", TextInput.hint "Your shop", TextInput.error "Required", TextInput.prefixText "https://", TextInput.maxLength 40 ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "input" ]
                    |> Query.has [ describedBy "site-hint site-error site-prefix site-counter" ]
        , test "an icon is not named" <|
            \_ ->
                TextInput.view [ TextInput.id "mail", TextInput.prefixIcon Icon.mail ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "input" ]
                    |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-describedby" "mail-prefix") ]
        , test "an input without an id points at nothing" <|
            \_ ->
                TextInput.view [ TextInput.suffixText "kg" ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.id "-suffix" ]
                    |> Query.count (Expect.equal 0)
        ]
