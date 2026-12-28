module PasswordInputEnterTest exposing (suite)

{-| `Klar.PasswordInput.onEnter`: a plain Enter sends the message once and cancels the
key press, so a surrounding `form` is not also submitted by the browser.
-}

import Expect
import Json.Encode as Encode
import Klar.PasswordInput as PasswordInput
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Password PasswordInput.Msg
    | SignIn


key : Bool -> String -> ( String, Encode.Value )
key shift name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool shift )
            , ( "altKey", Encode.bool False )
            ]
        )


input : List (PasswordInput.Attribute Msg) -> Query.Single Msg
input attrs =
    PasswordInput.view Password (PasswordInput.label "Password" :: attrs) (PasswordInput.init "pw")
        |> Query.fromHtml
        |> Query.find [ Selector.tag "input" ]


suite : Test
suite =
    describe "PasswordInput onEnter inside a form"
        [ test "Enter sends onEnter" <|
            \_ ->
                input [ PasswordInput.onEnter SignIn ]
                    |> Event.simulate (key False "Enter")
                    |> Event.expect SignIn
        , test "Enter is cancelled, so the form does not submit as well" <|
            \_ ->
                input [ PasswordInput.onEnter SignIn ]
                    |> Event.simulate (key False "Enter")
                    |> Event.expectPreventDefault
        , test "Shift+Enter sends nothing" <|
            \_ ->
                input [ PasswordInput.onEnter SignIn ]
                    |> Event.simulate (key True "Enter")
                    |> Event.toResult
                    |> Result.map (\_ -> ())
                    |> Expect.err
        , test "without onEnter, Enter is left to the form" <|
            \_ ->
                input []
                    |> Event.simulate (key False "Enter")
                    |> Event.toResult
                    |> Result.map (\_ -> ())
                    |> Expect.err
        ]
