module Page.SignIn exposing (Model, Msg, ended, init, update, view)

{-| The sign-in page: one card with email and password, and the demo users as buttons that
fill the email. It is drawn without the shell and has no `Context`: nobody is signed in yet.
-}

import Api
import Api.Session
import Context
import Copy
import Copy.Shell as Shell
import Dict
import Html exposing (Html)
import Html.Events
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme


type alias Model =
    { email : String
    , password : PasswordInput.State
    , submitting : Bool
    , failure : Maybe Remote.Problem
    , emailMissing : Bool
    , passwordMissing : Bool
    }


type Msg
    = EmailChanged String
    | PasswordMsg PasswordInput.Msg
    | Submit
    | PickDemoUser String
    | Got (Result Remote.Problem Api.Session.Session)
    | Ignored


init : Model
init =
    { email = ""
    , password = PasswordInput.init "sign-in-password"
    , submitting = False
    , failure = Nothing
    , emailMissing = False
    , passwordMissing = False
    }


{-| The form after a session ended under the person's hands: it says so.
-}
ended : Klar.Locale.Locale -> Model
ended locale =
    { init
        | failure =
            Just
                (Remote.problem Remote.unauthorized
                    |> Remote.withDetail (Klar.Locale.pick locale { nb = "Økten din er avsluttet. Logg inn igjen.", en = "Your session has ended. Sign in again." })
                )
    }


{-| A signed-in session comes out as the third part.
-}
update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Maybe Api.Session.Session )
update settings msg model =
    case msg of
        EmailChanged email ->
            ( { model | email = email, emailMissing = False }, Cmd.none, Nothing )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password, passwordMissing = False }, Cmd.map PasswordMsg cmd, Nothing )

        PickDemoUser email ->
            ( { model | email = email, emailMissing = False }, Klar.focus "sign-in-password" Ignored, Nothing )

        Submit ->
            let
                emailMissing =
                    String.isEmpty (String.trim model.email)

                passwordMissing =
                    String.isEmpty (PasswordInput.value model.password)
            in
            if model.submitting then
                ( model, Cmd.none, Nothing )

            else if emailMissing || passwordMissing then
                ( { model | emailMissing = emailMissing, passwordMissing = passwordMissing, failure = Nothing }
                , Klar.focus
                    (if emailMissing then
                        "sign-in-email"

                     else
                        "sign-in-password"
                    )
                    Ignored
                , Nothing
                )

            else
                ( { model | submitting = True, failure = Nothing }
                , Api.query
                    { language = Context.language settings
                    , path = "/api/session"
                    , body =
                        Encode.object
                            [ ( "email", Encode.string model.email )
                            , ( "password", Encode.string (PasswordInput.value model.password) )
                            ]
                    , decoder = Api.Session.sessionDecoder
                    , toMsg = Got
                    }
                , Nothing
                )

        Got (Ok session) ->
            ( init, Cmd.none, Just session )

        Got (Err failure) ->
            ( { model | submitting = False, failure = Just failure, password = PasswordInput.clear model.password }
            , Klar.focus "sign-in-password" Ignored
            , Nothing
            )

        Ignored ->
            ( model, Cmd.none, Nothing )


view : Settings -> List Api.Session.DemoUser -> Model -> Html Msg
view settings demoUsers model =
    let
        locale =
            Settings.locale settings

        passwordError =
            if model.passwordMissing then
                Just (Shell.passwordRequired locale)

            else
                model.failure |> Maybe.andThen (Api.fieldMessage "password")

        emailError =
            if model.emailMissing then
                Just (Shell.emailRequired locale)

            else
                model.failure |> Maybe.andThen (Api.fieldMessage "email")
    in
    Layout.container [ Layout.maxWidth 460, Layout.padding 6 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Text.title (Copy.appName locale)
            , Card.view [ Card.title (Shell.signIn locale), Card.id "sign-in" ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ Text.secondary (Shell.signInIntro locale)
                    , case model.failure of
                        Just failure ->
                            if Dict.isEmpty (KlarApi.fields failure) then
                                Alert.view [ Alert.tone Theme.Danger, Alert.title (Shell.signInFailed locale), Alert.settings settings ] (Api.reason locale failure)

                            else
                                Html.text ""

                        Nothing ->
                            Html.text ""
                    , Html.form [ Html.Events.onSubmit Submit ]
                        [ Layout.stack [ Layout.gap 3 ]
                            [ TextInput.view
                                [ TextInput.id "sign-in-email"
                                , TextInput.label (Shell.email locale)
                                , TextInput.email
                                , TextInput.autocomplete "username"
                                , TextInput.autofocus
                                , TextInput.value model.email
                                , TextInput.onInput EmailChanged
                                , TextInput.errorMaybe emailError
                                , TextInput.settings settings
                                ]
                            , PasswordInput.view PasswordMsg
                                [ PasswordInput.label (Shell.password locale)
                                , PasswordInput.currentPassword
                                , PasswordInput.errorMaybe passwordError
                                , PasswordInput.settings settings
                                ]
                                model.password
                            , Button.view
                                [ Button.primary
                                , Button.submit
                                , Button.loading model.submitting
                                , Button.id "sign-in-submit"
                                , Button.settings settings
                                ]
                                (if model.submitting then
                                    Shell.signingIn locale

                                 else
                                    Shell.signIn locale
                                )
                            ]
                        ]
                    ]
                ]
            , if List.isEmpty demoUsers then
                Html.text ""

              else
                Card.view [ Card.title (Shell.demoUsersTitle locale), Card.headingLevel 2 ]
                    [ Layout.stack [ Layout.gap 2 ]
                        [ Text.caption (Shell.demoUsersHint locale)
                        , Layout.row [ Layout.gap 2, Layout.wrap ]
                            (List.map
                                (\user ->
                                    Button.view
                                        [ Button.secondary
                                        , Button.small
                                        , Button.onClick (PickDemoUser user.email)
                                        , Button.settings settings
                                        ]
                                        (user.name ++ " (" ++ Copy.roleName locale user.role ++ ")")
                                )
                                demoUsers
                            )
                        ]
                    ]
            ]
        ]
