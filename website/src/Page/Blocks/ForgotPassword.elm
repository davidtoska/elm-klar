module Page.Blocks.ForgotPassword exposing (Model, Msg, init, update, view)

{-| Ask for a password reset link: one email field, a busy button, and a result
that replaces the form and takes focus, so a screen reader reads it.
-}

import Html exposing (Html)
import Klar
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form.Layout as FormLayout
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.StatusPage as StatusPage
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import Process
import Task


type alias Model =
    { email : String
    , showError : Bool
    , sending : Bool
    , sent : Bool
    }


init : Model
init =
    { email = "", showError = False, sending = False, sent = False }


type Msg
    = EmailChanged String
    | Submit
    | Sent
    | StartOver
    | NoOp


emailRules : List Validate.Validator
emailRules =
    [ Validate.required, Validate.email ]


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        EmailChanged value ->
            ( { model | email = value }, Cmd.none )

        Submit ->
            if model.sending then
                ( model, Cmd.none )

            else if Validate.firstError Locale.default emailRules model.email == Nothing then
                ( { model | showError = False, sending = True }, requestLink model.email )

            else
                ( { model | showError = True }, Klar.focus "forgot-email" NoOp )

        Sent ->
            ( { model | sending = False, sent = True }, Klar.focus "forgot-sent" NoOp )

        StartOver ->
            ( init, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


{-| Stands in for your request to the server. Answer the same whether or not the
address has an account, so the form does not reveal who has one.
-}
requestLink : String -> Cmd Msg
requestLink _ =
    Process.sleep 900 |> Task.perform (\_ -> Sent)


view : Settings -> Model -> Html Msg
view settings model =
    Layout.container [ Layout.maxWidth 420 ]
        [ Card.view [ Card.title "Reset your password", Card.headingLevel 3 ]
            [ if model.sent then
                StatusPage.view
                    [ StatusPage.id "forgot-sent"
                    , StatusPage.headingLevel 4
                    , StatusPage.title "Check your email"
                    , StatusPage.description ("If " ++ model.email ++ " has an account, a reset link is on its way. The link works for 30 minutes.")
                    , StatusPage.actions
                        [ Button.view [ Button.href (Link.internal "#/blocks/sign-in") ] "Back to sign in"
                        , Button.view [ Button.ghost, Button.onClick StartOver ] "Use another email"
                        ]
                    , StatusPage.settings settings
                    ]
                    StatusPage.success

              else
                FormLayout.view [ FormLayout.id "forgot-form", FormLayout.onSubmit Submit, FormLayout.stacked, FormLayout.settings settings ]
                    [ TextInput.view
                        [ TextInput.id "forgot-email"
                        , TextInput.label "Email"
                        , TextInput.hint "We send a link to set a new password."
                        , TextInput.email
                        , TextInput.autocomplete "email"
                        , TextInput.value model.email
                        , TextInput.onInput EmailChanged
                        , TextInput.errorMaybe
                            (if model.showError then
                                Validate.firstError (Settings.locale settings) emailRules model.email

                             else
                                Nothing
                            )
                        , TextInput.settings settings
                        ]
                    , Button.view [ Button.primary, Button.block, Button.submit, Button.loading model.sending, Button.settings settings ] "Send reset link"
                    , Link.view [ Link.settings settings ] (Link.internal "#/blocks/sign-in") "Back to sign in"
                    ]
            ]
        ]
