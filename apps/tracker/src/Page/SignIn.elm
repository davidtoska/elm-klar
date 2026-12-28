module Page.SignIn exposing
    ( Model
    , Msg
    , clear
    , init
    , update
    , view
    )

{-| The sign-in page: email, password, the demo people the server lists with `--demo`.
Enter in the password field and the button send one request; a second one is ignored while
the first is in flight.
-}

import Api exposing (DemoUser, Session)
import Context exposing (Context)
import Copy
import Copy.Failure
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Transport


type alias Model =
    { email : String
    , password : PasswordInput.State
    , problem : Maybe String
    , tried : Bool
    , demoUsers : List DemoUser
    , busy : Bool
    }


type Msg
    = EmailInput String
    | PickDemoUser String
    | PasswordMsg PasswordInput.Msg
    | Submit
    | Replied (Result Remote.Problem Session)
    | Focused
    | DemoUsersReply (Result Remote.Problem (List DemoUser))


init : ( Model, Cmd Msg )
init =
    ( { email = "", password = PasswordInput.init "login-password", problem = Nothing, tried = False, demoUsers = [], busy = False }
    , Api.get "demo-users" Api.demoUsersDecoder DemoUsersReply
    )


{-| Forget the password and the problem, after a sign-out or a switch of person.
-}
clear : Model -> Model
clear model =
    { model | password = PasswordInput.clear model.password, problem = Nothing, tried = False, busy = False }


{-| The third part is the session of a successful sign-in.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Session )
update ctx msg model =
    case msg of
        EmailInput value ->
            ( { model | email = value }, Cmd.none, Nothing )

        PickDemoUser email ->
            ( { model | email = email }, Cmd.none, Nothing )

        DemoUsersReply result ->
            ( { model | demoUsers = Result.withDefault [] result }, Cmd.none, Nothing )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd, Nothing )

        Submit ->
            if model.busy then
                ( model, Cmd.none, Nothing )

            else if String.trim model.email == "" || PasswordInput.value model.password == "" then
                -- The empty fields say so, and the first of them takes the focus.
                ( { model | tried = True, problem = Nothing }
                , Klar.focus
                    (if String.trim model.email == "" then
                        "login-email"

                     else
                        "login-password"
                    )
                    Focused
                , Nothing
                )

            else
                ( { model | problem = Nothing, busy = True }
                , Transport.send (Settings.locale ctx.settings)
                    (KlarApi.query (Api.basePath ++ "session")
                        (E.object [ ( "email", E.string model.email ), ( "password", E.string (PasswordInput.value model.password) ) ])
                        Api.sessionDecoder
                    )
                    Replied
                , Nothing
                )

        Focused ->
            ( model, Cmd.none, Nothing )

        Replied (Ok session) ->
            ( clear model, Cmd.none, Just session )

        Replied (Err problem) ->
            ( { model
                | busy = False
                , problem =
                    Just
                        (if Remote.kind problem == Remote.unauthorized then
                            Copy.attemptsFailed (Settings.locale ctx.settings)

                         else
                            Copy.Failure.message (Settings.locale ctx.settings) problem
                        )
              }
            , Cmd.none
            , Nothing
            )


{-| What an empty field says once a person has tried to sign in.
-}
missing : Locale -> Model -> String -> Maybe String
missing l model value =
    if model.tried && String.trim value == "" then
        Just (Copy.required l)

    else
        Nothing


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Settings.scope ctx.settings
        [ Layout.container [ Layout.maxWidth 520, Layout.padding 12 ]
            [ Layout.stack [ Layout.gap 6 ]
                [ Text.title (Copy.signInTitle l)
                , Text.lead (Copy.signInHint l)
                , Card.view [ Card.title (Copy.signIn l) ]
                    [ Layout.stack [ Layout.gap 4 ]
                        [ case model.problem of
                            Just message ->
                                Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings ctx.settings ] message

                            Nothing ->
                                Html.text ""
                        , TextInput.view
                            [ TextInput.id "login-email"
                            , TextInput.label (Copy.email l)
                            , TextInput.email
                            , TextInput.autocomplete "username"
                            , TextInput.autofocus
                            , TextInput.value model.email
                            , TextInput.onInput EmailInput
                            , TextInput.errorMaybe (missing l model model.email)
                            , TextInput.settings ctx.settings
                            ]
                        , PasswordInput.view PasswordMsg
                            [ PasswordInput.label (Copy.password l)
                            , PasswordInput.currentPassword
                            , PasswordInput.onEnter Submit
                            , PasswordInput.errorMaybe (missing l model (PasswordInput.value model.password))
                            , PasswordInput.settings ctx.settings
                            ]
                            model.password
                        , Button.view [ Button.primary, Button.id "sign-in", Button.onClick Submit, Button.loading model.busy, Button.settings ctx.settings ] (Copy.signIn l)
                        ]
                    ]
                , Text.caption (Copy.demoHint l)
                , if List.isEmpty model.demoUsers then
                    Html.text ""

                  else
                    Layout.row [ Layout.gap 2, Layout.wrap ]
                        (List.map
                            (\user ->
                                Button.view [ Button.small, Button.onClick (PickDemoUser user.email), Button.settings ctx.settings ]
                                    (user.name ++ " (" ++ user.role ++ ")")
                            )
                            model.demoUsers
                        )
                ]
            ]
        ]
