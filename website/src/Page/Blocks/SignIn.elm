module Page.Blocks.SignIn exposing (Model, Msg, init, update, view)

{-| A sign-in card: email and password, "remember me", a link to reset the
password, a busy button while the request runs, a wrong password in the summary of the
form and a request that failed in an alert.
-}

import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Klar.Theme exposing (Tone(..))
import Klar.Validate as Validate
import Process
import Task


type alias Model =
    { email : String
    , password : PasswordInput.State
    , remember : Bool
    , showErrors : Bool
    , sending : Bool
    , problem : Maybe Submission.Error
    , signedIn : Bool
    }


init : Model
init =
    { email = ""
    , password = PasswordInput.init "sign-in-password"
    , remember = True
    , showErrors = False
    , sending = False
    , problem = Nothing
    , signedIn = False
    }


type Msg
    = EmailChanged String
    | PasswordMsg PasswordInput.Msg
    | RememberChecked Bool
    | Submit
    | GotAnswer (Result Submission.Error ())
    | SignOut
    | FocusField String
    | NoOp


problems : Locale -> Model -> List Validate.Problem
problems locale model =
    Validate.collect locale
        [ ( "sign-in-email", [ Validate.required, Validate.email ], model.email )
        , ( "sign-in-password", [ Validate.required ], PasswordInput.value model.password )
        ]


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        EmailChanged value ->
            ( { model | email = value }, Cmd.none )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd )

        RememberChecked value ->
            ( { model | remember = value }, Cmd.none )

        Submit ->
            if model.sending then
                ( model, Cmd.none )

            else if List.isEmpty (problems Locale.default model) then
                ( { model | showErrors = False, sending = True, problem = Nothing, password = PasswordInput.hide model.password }
                , signIn model
                )

            else
                ( { model | showErrors = True }, FormLayout.focusSummary "sign-in-form" NoOp )

        GotAnswer (Ok ()) ->
            ( { model | sending = False, signedIn = True }, Cmd.none )

        GotAnswer (Err problem) ->
            ( { model | sending = False, problem = Just problem }
            , case problem of
                Submission.Rejected _ ->
                    FormLayout.focusSummary "sign-in-form" NoOp

                Submission.Failed _ ->
                    Klar.focus "sign-in-password" NoOp
            )

        SignOut ->
            ( init, Cmd.none )

        FocusField id ->
            ( model, Klar.focus id NoOp )

        NoOp ->
            ( model, Cmd.none )


{-| Stands in for your request to the server. Here the password "wrong" is wrong, and
"offline" does not reach the server. A wrong password is a problem of the form, not
`Remote.unauthorized`: no session has ended.
-}
signIn : Model -> Cmd Msg
signIn model =
    let
        answer =
            if PasswordInput.value model.password == "wrong" then
                Err
                    (Submission.Rejected
                        [ { field = "", message = "Wrong email or password. After five failed attempts the account is locked for 15 minutes." } ]
                    )

            else if PasswordInput.value model.password == "offline" then
                Err (Submission.Failed (Remote.problem Remote.network))

            else
                Ok ()
    in
    Process.sleep 900 |> Task.perform (\_ -> GotAnswer answer)


view : Settings -> Model -> Html Msg
view settings model =
    Layout.container [ Layout.maxWidth 420 ]
        [ Card.view [ Card.title "Sign in to Northwind", Card.subtitle "Use your work email.", Card.headingLevel 3 ]
            [ if model.signedIn then
                Alert.viewWith [ Alert.tone Success, Alert.title ("Signed in as " ++ model.email), Alert.settings settings ]
                    [ Button.view [ Button.small, Button.onClick SignOut ] "Sign out" ]

              else
                viewForm settings model
            ]
        ]


viewForm : Settings -> Model -> Html Msg
viewForm settings model =
    let
        locale =
            Settings.locale settings

        errors =
            if model.showErrors then
                problems locale model

            else
                []

        refused =
            case model.problem of
                Just (Submission.Rejected found) ->
                    found

                _ ->
                    []

        form =
            [ FormLayout.id "sign-in-form"
            , FormLayout.onSubmit Submit
            , FormLayout.labels [ ( "sign-in-email", "Email" ), ( "sign-in-password", "Password" ) ]
            , FormLayout.onFocusField FocusField
            , FormLayout.stacked
            , FormLayout.settings settings
            ]
    in
    FormLayout.view form
        [ FormLayout.errorSummary form (errors ++ refused)
        , case model.problem of
            Just (Submission.Failed problem) ->
                Alert.view [ Alert.tone Danger, Alert.title (Remote.title locale problem), Alert.settings settings ]
                    (Remote.detail locale problem |> Maybe.withDefault "")

            _ ->
                Html.text ""
        , TextInput.view
            [ TextInput.id "sign-in-email"
            , TextInput.label "Email"
            , TextInput.email
            , TextInput.autocomplete "username"
            , TextInput.value model.email
            , TextInput.onInput EmailChanged
            , TextInput.errorMaybe (Validate.errorFor "sign-in-email" errors)
            , TextInput.settings settings
            ]
        , PasswordInput.view PasswordMsg
            [ PasswordInput.label "Password"
            , PasswordInput.currentPassword
            , PasswordInput.errorMaybe (Validate.errorFor "sign-in-password" errors)
            , PasswordInput.settings settings
            ]
            model.password
        , Layout.row [ Layout.justifyBetween, Layout.alignCenter, Layout.wrap ]
            [ Checkbox.view [ Checkbox.label "Remember me for 30 days", Checkbox.checked model.remember, Checkbox.onCheck RememberChecked ]
            , Link.view [ Link.settings settings ] (Link.internal "#/blocks/forgot-password") "Forgot password?"
            ]
        , Button.view [ Button.primary, Button.block, Button.submit, Button.loading model.sending, Button.settings settings ] "Sign in"
        ]
