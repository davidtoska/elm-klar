module PasswordInputToggleTest exposing (suite)

{-| `Klar.PasswordInput`: the show/hide button names the input it controls, says
what it does with a name that changes (and so has no `aria-pressed`), and keeps the
focus in the input when it is clicked with the mouse.
-}

import Expect
import Html.Attributes as Attr
import Klar.PasswordInput as PasswordInput
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Password PasswordInput.Msg


toggle : PasswordInput.State -> Query.Single Msg
toggle state =
    PasswordInput.view Password [ PasswordInput.label "Password" ] state
        |> Query.fromHtml
        |> Query.find [ Selector.class "klar-password__toggle" ]


suite : Test
suite =
    describe "PasswordInput show/hide button"
        [ test "it controls the input" <|
            \_ -> toggle (PasswordInput.init "pw") |> Query.has [ Selector.attribute (Attr.attribute "aria-controls" "pw") ]
        , test "its name changes and it has no aria-pressed" <|
            \_ ->
                toggle (PasswordInput.reveal (PasswordInput.init "pw"))
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.attribute "aria-label" "Hide password") ]
                        , Query.hasNot [ Selector.attribute (Attr.attribute "aria-pressed" "true") ]
                        , Query.hasNot [ Selector.attribute (Attr.attribute "aria-pressed" "false") ]
                        ]
        , test "a mouse press is kept from moving the focus out of the input" <|
            \_ ->
                toggle (PasswordInput.init "pw")
                    |> Event.simulate Event.mouseDown
                    |> Event.expectPreventDefault
        , test "the toggle keeps the password" <|
            \_ ->
                toggle (PasswordInput.setValue "s3cret pass" (PasswordInput.init "pw"))
                    |> Event.simulate Event.click
                    |> Event.toResult
                    |> Result.map (\(Password inner) -> PasswordInput.update inner (PasswordInput.setValue "s3cret pass" (PasswordInput.init "pw")) |> Tuple.first)
                    |> Result.map (\state -> ( PasswordInput.value state, PasswordInput.isRevealed state ))
                    |> Expect.equal (Ok ( "s3cret pass", True ))
        ]
