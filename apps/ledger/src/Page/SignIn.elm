module Page.SignIn exposing (Model, Msg, expired, init, update, view)

{-| The sign-in page: one card with email and password, and the demo users as a list that
fills the email. It is drawn without the shell and has no `Context`: nobody is signed in yet.
-}

import Api
import Api.Session
import Copy
import Copy.Shell as Shell
import Dict
import Html exposing (Html)
import Html.Events
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.PasswordInput as PasswordInput
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme


type alias Model =
    { email : String
    , password : PasswordInput.State
    , submitting : Bool
    , failure : Maybe Api.Failure
    , attempts : Int
    , ended : Bool
    }


type Msg
    = EmailChanged String
    | PasswordMsg PasswordInput.Msg
    | Submit
    | PickDemoUser String
    | Got (Result Api.Failure Api.Session.Session)
    | Ignored


init : Model
init =
    { email = "", password = PasswordInput.init "sign-in-password", submitting = False, failure = Nothing, attempts = 0, ended = False }


{-| The sign-in page after the session ended under the person's hands (C13): it says so.
-}
expired : Model
expired =
    { init | ended = True }


{-| The seed names the page's Idempotency-Keys. A signed-in session comes out as the third part.
-}
update : String -> Msg -> Model -> ( Model, Cmd Msg, Maybe Api.Session.Session )
update seed msg model =
    case msg of
        EmailChanged email ->
            ( { model | email = email }, Cmd.none, Nothing )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd, Nothing )

        PickDemoUser email ->
            ( { model | email = email }, Klar.focus "sign-in-password" Ignored, Nothing )

        Submit ->
            if model.submitting then
                ( model, Cmd.none, Nothing )

            else
                ( { model | submitting = True, failure = Nothing, attempts = model.attempts + 1 }
                , Api.request
                    { method = "POST"
                    , path = "/api/session"
                    , key = "ledger-" ++ seed ++ "-signin-" ++ String.fromInt model.attempts
                    , body =
                        Just
                            (Encode.object
                                [ ( "email", Encode.string model.email )
                                , ( "password", Encode.string (PasswordInput.value model.password) )
                                ]
                            )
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


{-| The demo users of the sign-in page: address, name and role (passwords are in the README).
-}
demoUsers : List ( String, String, String )
demoUsers =
    [ ( "ingrid.admin@ledger.example", "Ingrid Solheim", "admin" )
    , ( "henrik.admin@ledger.example", "Henrik Aas", "admin" )
    , ( "kari.controller@ledger.example", "Kari Hansen", "controller" )
    , ( "jonas.controller@ledger.example", "Jonas Lie", "controller" )
    , ( "anna.accountant@ledger.example", "Anna Berg", "accountant" )
    , ( "ola.accountant@ledger.example", "Ola Nilsen", "accountant" )
    , ( "sara.sales@ledger.example", "Sara Dahl", "sales" )
    , ( "vera.auditor@ledger.example", "Vera Lund", "auditor" )
    , ( "rolf.former@ledger.example", "Rolf Moen", "accountant" )
    ]


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        passwordError =
            model.failure |> Maybe.andThen (Api.fieldMessage "password")

        emailError =
            model.failure |> Maybe.andThen (Api.fieldMessage "email")
    in
    Layout.container [ Layout.maxWidth 460, Layout.padding 6 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Text.title (Copy.appName locale)
            , Card.view [ Card.title (Shell.signIn locale), Card.id "sign-in" ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ Text.secondary (Shell.signInIntro locale)
                    , if model.ended then
                        Alert.view [ Alert.tone Theme.Warning, Alert.id "session-ended", Alert.settings settings ] (Shell.sessionEnded locale)

                      else
                        Html.text ""
                    , case model.failure of
                        Just failure ->
                            if Dict.isEmpty failure.fields then
                                Alert.view [ Alert.tone Theme.Danger, Alert.title (Shell.signInFailed locale), Alert.settings settings ] (failureText failure)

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
                                , TextInput.required
                                , TextInput.value model.email
                                , TextInput.onInput EmailChanged
                                , TextInput.errorMaybe emailError
                                , TextInput.settings settings
                                ]
                            , PasswordInput.view PasswordMsg
                                [ PasswordInput.label (Shell.password locale)
                                , PasswordInput.currentPassword
                                , PasswordInput.required
                                , PasswordInput.errorMaybe passwordError
                                , PasswordInput.onEnter Submit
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
            , Card.view [ Card.title (Shell.demoUsersTitle locale), Card.headingLevel 2 ]
                [ Layout.stack [ Layout.gap 2 ]
                    [ Text.caption (Shell.demoUsersHint locale)
                    , Layout.row [ Layout.gap 2, Layout.wrap ]
                        (List.map
                            (\( email, name, role ) ->
                                Button.view
                                    [ Button.secondary
                                    , Button.small
                                    , Button.onClick (PickDemoUser email)
                                    , Button.settings settings
                                    ]
                                    (name ++ " (" ++ Copy.roleName locale role ++ ")")
                            )
                            demoUsers
                        )
                    ]
                ]
            ]
        ]


failureText : Api.Failure -> String
failureText failure =
    if String.isEmpty failure.message then
        failure.code

    else
        failure.message
