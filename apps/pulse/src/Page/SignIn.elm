module Page.SignIn exposing (Model, Msg, init, sessionEnded, update, view)

{-| Screen 1: sign in. Drawn without the shell. The demo users come from `/api/demo-users` (COMMON 1.5).
-}

import Api exposing (DemoUser, Session)
import Copy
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
import Klar.Locale exposing (Locale)
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Transport


type alias Model =
    { email : String
    , password : PasswordInput.State
    , submitting : Bool
    , failure : Maybe Remote.Problem
    , demoUsers : Remote (List DemoUser)
    }


type Msg
    = EmailChanged String
    | PickDemo String
    | PasswordMsg PasswordInput.Msg
    | Submit
    | Entered (Result Remote.Problem Session)
    | GotDemoUsers (Result Remote.Problem (List DemoUser))
    | Focused


init : Locale -> ( Model, Cmd Msg )
init locale =
    ( { email = "", password = PasswordInput.init "sign-in-password", submitting = False, failure = Nothing, demoUsers = Remote.Loading }
    , Api.get locale "/demo-users" Api.demoUsersDecoder GotDemoUsers
    )


{-| The server ended the session: say so above the form.
-}
sessionEnded : Model -> Model
sessionEnded model =
    { model | submitting = False, password = PasswordInput.clear model.password, failure = Just (Remote.problem Remote.unauthorized) }


{-| The third part is the session when the person is in.
-}
update : Locale -> Msg -> Model -> ( Model, Cmd Msg, Maybe Session )
update locale msg model =
    case msg of
        EmailChanged email ->
            ( { model | email = email }, Cmd.none, Nothing )

        PickDemo email ->
            ( { model | email = email }, Klar.focus "sign-in-password" Focused, Nothing )

        Focused ->
            ( model, Cmd.none, Nothing )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd, Nothing )

        Submit ->
            if model.submitting then
                ( model, Cmd.none, Nothing )

            else
                ( { model | submitting = True, failure = Nothing }
                , Transport.send locale
                    (KlarApi.query "/api/session"
                        (E.object [ ( "email", E.string model.email ), ( "password", E.string (PasswordInput.value model.password) ) ])
                        Api.sessionDecoder
                    )
                    Entered
                , Nothing
                )

        Entered (Ok session) ->
            ( { model | submitting = False, password = PasswordInput.clear model.password, failure = Nothing }, Cmd.none, Just session )

        Entered (Err failure) ->
            ( { model | submitting = False, failure = Just failure }, Cmd.none, Nothing )

        GotDemoUsers result ->
            ( { model | demoUsers = Remote.settle model.demoUsers result }, Cmd.none, Nothing )


view : Settings -> Model -> Html Msg
view settings model =
    let
        l =
            Settings.locale settings

        problem field =
            model.failure |> Maybe.andThen (\failure -> Dict.get field (KlarApi.fields failure))

        general =
            model.failure
                |> Maybe.andThen
                    (\failure ->
                        if not (Dict.isEmpty (KlarApi.fields failure)) then
                            Nothing

                        else if KlarApi.code failure == "badCredentials" then
                            Just (Copy.signInBadCredentials l)

                        else if KlarApi.sessionEnded failure then
                            Just (Copy.signInEnded l)

                        else if Remote.kind failure == Remote.tooManyRequests then
                            Just (Copy.signInTooMany l)

                        else
                            Just (Api.explain l failure)
                    )
    in
    Layout.container [ Layout.maxWidth 720, Layout.padding 10 ]
        [ Layout.stack [ Layout.gap 6 ]
            [ Layout.row [ Layout.gap 3, Layout.alignCenter ] [ Icon.sized Icon.Huge Icon.activity, Text.title "Pulse" ]
            , Text.lead (Copy.signInLead l)
            , Card.view [ Card.title (Copy.signIn l), Card.headingLevel 2 ]
                [ Layout.stack [ Layout.gap 4 ]
                    [ case general of
                        Just message ->
                            Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.id "sign-in-problem", Alert.settings settings ] message

                        Nothing ->
                            Html.text ""
                    , TextInput.view
                        [ TextInput.id "sign-in-email"
                        , TextInput.label (Copy.email l)
                        , TextInput.email
                        , TextInput.autocomplete "username"
                        , TextInput.value model.email
                        , TextInput.onInput EmailChanged
                        , TextInput.onEnter Submit
                        , TextInput.errorMaybe (problem "email")
                        , TextInput.settings settings
                        ]
                    , PasswordInput.view PasswordMsg
                        [ PasswordInput.label (Copy.password l)
                        , PasswordInput.currentPassword
                        , PasswordInput.onEnter Submit
                        , PasswordInput.errorMaybe (problem "password")
                        , PasswordInput.settings settings
                        ]
                        model.password
                    , Button.view [ Button.primary, Button.id "sign-in", Button.onClick Submit, Button.loading model.submitting, Button.settings settings ] (Copy.signIn l)
                    ]
                ]
            , Card.view [ Card.title (Copy.signInDemoUsers l), Card.subtitle (Copy.signInDemoUsersHint l), Card.headingLevel 2 ]
                (RemoteView.view [ RemoteView.id "demo-users", RemoteView.settings settings ]
                    model.demoUsers
                    (\users ->
                        [ Layout.row [ Layout.gap 2, Layout.wrap ]
                            (List.map
                                (\demo ->
                                    Button.view [ Button.secondary, Button.small, Button.onClick (PickDemo demo.email), Button.settings settings ]
                                        (demo.name ++ Copy.comma ++ Copy.roleName l demo.role)
                                )
                                users
                            )
                        ]
                    )
                )
            ]
        ]
