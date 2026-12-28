module Page.SignIn exposing (Config, Model, Msg(..), clearPassword, credentials, init, update, view)

{-| The sign-in page: the form, and the demo users whose click fills the email. The page keeps
what is typed; Main sends `Submit` to the server and holds the session.
-}

import Api exposing (DemoUser)
import Context exposing (Context)
import Copy
import Copy.Failure as Failure
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme


type alias Model =
    { email : String
    , password : PasswordInput.State
    }


type Msg
    = Email String
    | Pick String
    | Password PasswordInput.Msg
    | Submit
    | Focused


init : Model
init =
    { email = "", password = PasswordInput.init "sign-in-password" }


{-| `Submit` changes nothing here: Main sees it and sends `credentials`.
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Email email ->
            ( { model | email = email }, Cmd.none )

        Pick email ->
            ( { model | email = email }, Klar.focus "sign-in-password" Focused )

        Password inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map Password cmd )

        Submit ->
            ( model, Cmd.none )

        Focused ->
            ( model, Cmd.none )


credentials : Model -> E.Value
credentials model =
    E.object [ ( "email", E.string model.email ), ( "password", E.string (PasswordInput.value model.password) ) ]


clearPassword : Model -> Model
clearPassword model =
    { model | password = PasswordInput.clear model.password }


type alias Config msg =
    { context : Context
    , model : Model
    , failure : Maybe Remote.Problem
    , busy : Bool
    , demoUsers : Remote (List DemoUser)
    , toMsg : Msg -> msg
    }


view : Config msg -> Html msg
view config =
    let
        settings =
            config.context.settings

        locale =
            config.context.locale

        problem field =
            config.failure |> Maybe.andThen (\failure -> Dict.get field (KlarApi.fields failure))

        generalProblem =
            case config.failure of
                Just failure ->
                    if Dict.isEmpty (KlarApi.fields failure) then
                        Just
                            (if KlarApi.code failure == "badCredentials" then
                                Copy.wrongCredentials locale

                             else if KlarApi.sessionEnded failure then
                                Copy.sessionExpired locale

                             else
                                Failure.text locale failure
                            )

                    else
                        Nothing

                Nothing ->
                    Nothing
    in
    Settings.scope settings
        [ Layout.container [ Layout.maxWidth 720, Layout.padding 10 ]
            [ Layout.stack [ Layout.gap 6 ]
                [ Layout.row [ Layout.gap 3, Layout.alignCenter ] [ Icon.sized Icon.Huge Icon.truck, Text.title (Copy.appName locale) ]
                , Text.lead (Copy.signInIntro locale)
                , Card.view [ Card.title (Copy.signInTitle locale), Card.subtitle (Copy.demoSynthetic locale) ]
                    [ Layout.stack [ Layout.gap 4 ]
                        [ case generalProblem of
                            Just message ->
                                Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.settings settings ] message

                            Nothing ->
                                Html.text ""
                        , TextInput.view
                            [ TextInput.id "sign-in-email"
                            , TextInput.label (Copy.email locale)
                            , TextInput.email
                            , TextInput.value config.model.email
                            , TextInput.onInput (config.toMsg << Email)
                            , TextInput.autocomplete "username"
                            , TextInput.errorMaybe (problem "email")
                            , TextInput.settings settings
                            ]
                        , PasswordInput.view (config.toMsg << Password)
                            [ PasswordInput.label (Copy.password locale)
                            , PasswordInput.currentPassword
                            , PasswordInput.onEnter (config.toMsg Submit)
                            , PasswordInput.errorMaybe (problem "password")
                            , PasswordInput.settings settings
                            ]
                            config.model.password
                        , Button.view [ Button.primary, Button.id "sign-in", Button.submit, Button.onClick (config.toMsg Submit), Button.loading config.busy, Button.settings settings ] (Copy.signIn locale)
                        ]
                    ]
                , if Remote.toMaybe config.demoUsers == Just [] then
                    Html.text ""

                  else
                    Card.view [ Card.title (Copy.demoUsers locale), Card.subtitle (Copy.demoUsersHint locale), Card.headingLevel 2 ]
                        (RemoteView.view [ RemoteView.id "demo-users", RemoteView.settings settings ]
                            config.demoUsers
                            (\users ->
                                [ Layout.row [ Layout.gap 2, Layout.wrap ]
                                    (List.map
                                        (\demo ->
                                            Button.view [ Button.secondary, Button.small, Button.onClick (config.toMsg (Pick demo.email)), Button.settings settings ]
                                                (demo.name ++ " · " ++ Copy.role locale demo.role)
                                        )
                                        users
                                    )
                                ]
                            )
                        )
                ]
            ]
        ]
