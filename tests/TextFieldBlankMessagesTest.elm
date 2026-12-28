module TextFieldBlankMessagesTest exposing (suite)

{-| A blank hint or error is none: the control of every text field built on
`Klar.Internal.TextField.controlAttributes` has no `aria-invalid` and no
`aria-describedby` that names an element which is not drawn.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.MaskedInput as MaskedInput
import Klar.PasswordInput as PasswordInput
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


clean : String -> Html msg -> Expect.Expectation
clean tag html =
    let
        control =
            html |> Query.fromHtml |> Query.find [ Selector.tag tag, Selector.id "f" ]
    in
    Expect.all
        [ \_ -> control |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-invalid" "true") ]
        , \_ -> control |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-describedby" "f-error") ]
        , \_ -> control |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-describedby" "f-hint") ]
        , \_ -> html |> Query.fromHtml |> Query.findAll [ Selector.id "f-error" ] |> Query.count (Expect.equal 0)
        , \_ -> html |> Query.fromHtml |> Query.findAll [ Selector.id "f-hint" ] |> Query.count (Expect.equal 0)
        ]
        ()


real : String -> Html msg -> Expect.Expectation
real tag html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.tag tag, Selector.id "f" ]
        |> Query.has
            [ Selector.attribute (Attr.attribute "aria-invalid" "true")
            , Selector.attribute (Attr.attribute "aria-describedby" "f-hint f-error")
            ]


suite : Test
suite =
    describe "text fields: blank hint and error are none"
        [ test "MaskedInput" <|
            \_ ->
                MaskedInput.view identity
                    [ MaskedInput.hint "  ", MaskedInput.errorMaybe (Just "") ]
                    (MaskedInput.init "f" MaskedInput.norwegianPostalCode)
                    |> clean "input"
        , test "TextInput" <|
            \_ -> TextInput.view [ TextInput.id "f", TextInput.hint "", TextInput.errorMaybe (Just " ") ] |> clean "input"
        , test "TextArea" <|
            \_ -> TextArea.view [ TextArea.id "f", TextArea.hint "", TextArea.errorMaybe (Just "") ] |> clean "textarea"
        , test "PasswordInput" <|
            \_ ->
                PasswordInput.view identity
                    [ PasswordInput.hint "", PasswordInput.errorMaybe (Just "") ]
                    (PasswordInput.init "f")
                    |> clean "input"
        , test "a real hint and error still point at the elements that are drawn" <|
            \_ -> TextInput.view [ TextInput.id "f", TextInput.hint "Hint", TextInput.error "Wrong" ] |> real "input"
        ]
