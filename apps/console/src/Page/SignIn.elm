module Page.SignIn exposing (Model, Msg, init, load, update, view)

{-| The sign-in page: one card with email and password, and with `--demo` the demo users in two
groups (staff, the customer's members); a row fills the form. It is drawn without the shell and
has no `Context`: nobody is signed in yet.
-}

import Api
import Api.Session exposing (DemoUser)
import Copy
import Copy.Sso as SsoTexts
import Dict
import Html exposing (Html)
import Html.Events
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.PasswordInput as PasswordInput
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route


type alias Model =
    { email : String
    , password : PasswordInput.State
    , submitting : Bool
    , failure : Maybe Api.Failure
    , attempts : Int
    , ended : Bool
    , demoUsers : List DemoUser
    }


type Msg
    = EmailChanged String
    | PasswordMsg PasswordInput.Msg
    | Submit
    | Pick DemoUser
    | Got (Result Api.Failure Api.Session.Session)
    | GotDemoUsers (Result Api.Failure (List DemoUser))
    | Ignored


{-| `ended` is true when the person was signed in a moment ago and the server ended the session.
-}
init : Bool -> Model
init ended =
    { email = ""
    , password = PasswordInput.init "sign-in-password"
    , submitting = False
    , failure = Nothing
    , attempts = 0
    , ended = ended
    , demoUsers = []
    }


{-| Ask for the demo users. Without `--demo` the server answers 404 and the list stays empty.
-}
load : Settings -> Cmd Msg
load settings =
    Api.request
        { locale = Settings.locale settings
        , method = "GET"
        , path = "/api/demo-users"
        , key = ""
        , body = Nothing
        , decoder = Api.Session.demoUsersDecoder
        , toMsg = GotDemoUsers
        }


{-| The seed names the page's Idempotency-Keys. A signed-in session comes out as the third part.
-}
update : Settings -> String -> Msg -> Model -> ( Model, Cmd Msg, Maybe Api.Session.Session )
update settings seed msg model =
    case msg of
        EmailChanged email ->
            ( { model | email = email }, Cmd.none, Nothing )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd, Nothing )

        Pick user ->
            ( { model | email = user.email, password = PasswordInput.setValue ("console-" ++ user.role ++ "-1") model.password, failure = Nothing }
            , Klar.focus "sign-in-submit" Ignored
            , Nothing
            )

        Submit ->
            if model.submitting then
                ( model, Cmd.none, Nothing )

            else
                ( { model | submitting = True, failure = Nothing, attempts = model.attempts + 1 }
                , Api.request
                    { locale = Settings.locale settings
                    , method = "POST"
                    , path = "/api/session"
                    , key = "console-" ++ seed ++ "-signin-" ++ String.fromInt model.attempts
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
            ( init False, Cmd.none, Just session )

        Got (Err failure) ->
            ( { model | submitting = False, failure = Just failure, password = PasswordInput.clear model.password }
            , Klar.focus
                (if Api.fieldMessage "email" failure == Nothing then
                    "sign-in-password"

                 else
                    "sign-in-email"
                )
                Ignored
            , Nothing
            )

        GotDemoUsers (Ok users) ->
            ( { model | demoUsers = users }, Cmd.none, Nothing )

        GotDemoUsers (Err _) ->
            ( model, Cmd.none, Nothing )

        Ignored ->
            ( model, Cmd.none, Nothing )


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
            , Card.view [ Card.title (Copy.signIn locale), Card.id "sign-in" ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ Text.secondary (Copy.signInIntro locale)
                    , if model.ended && model.failure == Nothing then
                        Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.settings settings ] (Copy.sessionEnded locale)

                      else
                        Html.text ""
                    , case model.failure of
                        Just failure ->
                            if failure.code == "ssoRequired" then
                                Layout.stack [ Layout.gap 3, Layout.id "sign-in-sso" ]
                                    [ Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] failure.message
                                    , Button.view [ Button.primary, Button.id "sign-in-sso-continue", Button.href (Link.internal (Route.href (Route.SsoLogin (slugFrom failure)))), Button.settings settings ] (SsoTexts.continueWith locale)
                                    ]

                            else if Dict.isEmpty failure.fields then
                                Alert.view [ Alert.tone Theme.Danger, Alert.title (Copy.signInFailed locale), Alert.settings settings ] (failureText failure)

                            else
                                Html.text ""

                        Nothing ->
                            Html.text ""
                    , Html.form [ Html.Events.onSubmit Submit ]
                        [ Layout.stack [ Layout.gap 3 ]
                            [ TextInput.view
                                [ TextInput.id "sign-in-email"
                                , TextInput.label (Copy.email locale)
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
                                [ PasswordInput.label (Copy.password locale)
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
                                    Copy.signingIn locale

                                 else
                                    Copy.signIn locale
                                )
                            ]
                        ]
                    ]
                ]
            , demoUsers settings model.demoUsers
            ]
        ]


demoUsers : Settings -> List DemoUser -> Html Msg
demoUsers settings users =
    let
        locale =
            Settings.locale settings

        staff =
            List.filter (\u -> u.scope == "staff") users

        members =
            List.filter (\u -> u.scope /= "staff") users

        group title list =
            if List.isEmpty list then
                []

            else
                [ Text.strong title
                , ListItem.list [ ListItem.ariaLabel title, ListItem.settings settings ]
                    (List.map
                        (\u ->
                            ListItem.view
                                [ ListItem.avatar u.name
                                , ListItem.secondary (u.email ++ " · " ++ roleLabel u)
                                , ListItem.onClick (Pick u)
                                ]
                                u.name
                        )
                        list
                    )
                ]

        roleLabel u =
            if u.scope == "staff" then
                Copy.roleName locale u.role

            else
                Copy.tenantRoleName locale u.roleName
    in
    if List.isEmpty users then
        Html.text ""

    else
        Card.view [ Card.title (Copy.demoUsersTitle locale), Card.headingLevel 2 ]
            [ Layout.stack [ Layout.gap 2 ]
                (Text.caption (Copy.demoUsersHint locale)
                    :: group (Copy.demoStaff locale) staff
                    ++ group
                        (members |> List.head |> Maybe.map (\u -> Copy.demoCustomers locale u.tenantName) |> Maybe.withDefault "")
                        members
                )
            ]


failureText : Api.Failure -> String
failureText failure =
    if String.isEmpty failure.message then
        failure.code

    else
        failure.message


{-| The organisation whose identity provider the refusal points to.
-}
slugFrom : Api.Failure -> String
slugFrom failure =
    failure.current
        |> Maybe.andThen (Decode.decodeValue (Decode.field "slug" Decode.string) >> Result.toMaybe)
        |> Maybe.withDefault ""
