module Page.SignIn exposing (Config, view)

{-| The sign-in page: the form, and the demo users whose click fills the email.
-}

import Api exposing (DemoUser, Failure)
import Context exposing (Context)
import Copy
import Dict
import Html exposing (Html)
import Klar.Alert as Alert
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


type alias Config msg =
    { context : Context
    , failure : Maybe Failure
    , email : String
    , password : PasswordInput.State
    , busy : Bool
    , demoUsers : Remote (List DemoUser)
    , onEmail : String -> msg
    , onPassword : PasswordInput.Msg -> msg
    , onSubmit : msg
    , onPick : String -> msg
    }


view : Config msg -> Html msg
view config =
    let
        settings =
            config.context.settings

        locale =
            config.context.locale

        problem field =
            config.failure |> Maybe.andThen (\failure -> Dict.get field failure.fields)

        generalProblem =
            case config.failure of
                Just failure ->
                    if Dict.isEmpty failure.fields then
                        Just
                            (if failure.status == 401 && failure.code == "badCredentials" then
                                Copy.wrongCredentials locale

                             else if failure.status == 401 then
                                Copy.sessionExpired locale

                             else
                                failure.message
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
                            , TextInput.value config.email
                            , TextInput.onInput config.onEmail
                            , TextInput.autocomplete "username"
                            , TextInput.errorMaybe (problem "email")
                            , TextInput.settings settings
                            ]
                        , PasswordInput.view config.onPassword
                            [ PasswordInput.label (Copy.password locale)
                            , PasswordInput.currentPassword
                            , PasswordInput.onEnter config.onSubmit
                            , PasswordInput.errorMaybe (problem "password")
                            , PasswordInput.settings settings
                            ]
                            config.password
                        , Button.view [ Button.primary, Button.id "sign-in", Button.submit, Button.onClick config.onSubmit, Button.loading config.busy, Button.settings settings ] (Copy.signIn locale)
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
                                            Button.view [ Button.secondary, Button.small, Button.onClick (config.onPick demo.email), Button.settings settings ]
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
