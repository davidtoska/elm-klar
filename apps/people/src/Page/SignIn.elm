module Page.SignIn exposing (Model, Msg, init, update, view)

{-| The sign-in page, shown whenever there is no session. The demo users listed by the
server fill the form; the demo password is `people-<name before the @>-1`.
-}

import Api
import Api.Session as Session exposing (DemoUser)
import Context exposing (Out(..))
import Copy
import Dict
import Html exposing (Html)
import Json.Decode as D
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form.Layout as FormLayout
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale as Locale
import Klar.Overlay as Overlay
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Transport
import Ui


type alias Model =
    { email : String
    , password : PasswordInput.State
    , signingIn : Bool
    , demoUsers : List DemoUser
    , failure : Maybe Remote.Problem
    }


type Msg
    = EmailChanged String
    | PasswordMsg PasswordInput.Msg
    | UseDemoUser DemoUser
    | GotDemoUsers (Result Remote.Problem (List DemoUser))
    | Submit
    | Replied (Result Remote.Problem ())
    | UseLocale String


init : Locale.Locale -> ( Model, Cmd Msg )
init locale =
    ( { email = "", password = PasswordInput.init "sign-in-password", signingIn = False, demoUsers = [], failure = Nothing }
    , Api.get locale "/api/demo-users" Session.demoUsersDecoder GotDemoUsers
    )


update : Locale.Locale -> Msg -> Model -> ( Model, Cmd Msg, List Context.Out )
update locale msg model =
    case msg of
        EmailChanged value ->
            ( { model | email = value }, Cmd.none, [] )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd, [] )

        UseDemoUser user ->
            ( { model | email = user.email, password = PasswordInput.setValue (demoPassword user.email) model.password }, Cmd.none, [] )

        GotDemoUsers (Ok users) ->
            ( { model | demoUsers = users }, Cmd.none, [] )

        GotDemoUsers (Err _) ->
            ( model, Cmd.none, [] )

        Submit ->
            if model.signingIn then
                ( model, Cmd.none, [] )

            else
                ( { model | signingIn = True, failure = Nothing }
                , Transport.send locale (KlarApi.query "/api/session" (Session.sessionBody model.email (PasswordInput.value model.password)) (D.succeed ())) Replied
                , []
                )

        Replied (Ok ()) ->
            -- the next one who sees this form may be somebody else
            ( { model | signingIn = False, email = "", password = PasswordInput.clear model.password }, Cmd.none, [ SignedIn ] )

        Replied (Err failure) ->
            ( { model | signingIn = False, failure = Just failure }, Cmd.none, [] )

        UseLocale code ->
            ( model, Cmd.none, [ ChooseLocale code ] )


{-| The demo password follows the name before the @ (see the README).
-}
demoPassword : String -> String
demoPassword email =
    "people-" ++ (String.split "@" email |> List.head |> Maybe.withDefault "") ++ "-1"


{-| `notice` is the text of a session that ended, shown above the form.
-}
view : Settings -> Maybe String -> Model -> Html Msg
view settings notice model =
    let
        lang =
            Settings.locale settings

        problem =
            case model.failure of
                Just failure ->
                    Just (Ui.explain lang failure)

                Nothing ->
                    notice
    in
    Ui.centered settings
        [ Overlay.host
            { attributes = []
            , overlays = []
            , page =
                [ Layout.stack [ Layout.gap 6 ]
                    [ Layout.row [ Layout.gap 3, Layout.alignCenter ] [ Icon.sized Icon.Huge Icon.users, Text.title "People" ]
                    , Text.lead (Copy.signInLead lang)
                    , Card.view [ Card.title (Copy.signInTitle lang) ]
                        [ FormLayout.view [ FormLayout.id "sign-in-form", FormLayout.onSubmit Submit, FormLayout.settings settings ]
                            [ TextInput.view
                                [ TextInput.label (Copy.email lang)
                                , TextInput.value model.email
                                , TextInput.onInput EmailChanged
                                , TextInput.onEnter Submit
                                , TextInput.email
                                , TextInput.autocomplete "username"
                                , TextInput.id "sign-in-email"
                                , TextInput.errorMaybe (model.failure |> Maybe.andThen (KlarApi.fields >> Dict.get "email"))
                                , TextInput.settings settings
                                ]
                            , PasswordInput.view PasswordMsg
                                [ PasswordInput.label (Copy.password lang)
                                , PasswordInput.onEnter Submit
                                , PasswordInput.currentPassword
                                , PasswordInput.errorMaybe (model.failure |> Maybe.andThen (KlarApi.fields >> Dict.get "password"))
                                , PasswordInput.settings settings
                                ]
                                model.password
                            , case problem of
                                Just message ->
                                    Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings settings ] message

                                Nothing ->
                                    Html.text ""
                            , Button.view [ Button.primary, Button.settings settings, Button.id "sign-in", Button.loading model.signingIn, Button.onClick Submit ] (Copy.signInLabel lang)
                            ]
                        ]
                    , Card.view [ Card.title (Copy.demoUsers lang), Card.subtitle (Copy.demoHint lang) ]
                        [ ListItem.list [ ListItem.ariaLabel (Copy.demoUsers lang) ]
                            (List.map
                                (\user ->
                                    ListItem.view
                                        [ ListItem.secondary (Ui.roleLabel lang user.role)
                                        , ListItem.icon Icon.user
                                        , ListItem.onClick (UseDemoUser user)
                                        ]
                                        user.name
                                )
                                model.demoUsers
                            )
                        ]
                    , SegmentedControl.view
                        [ SegmentedControl.label (Locale.pick lang { nb = "Språk", en = "Language" })
                        , SegmentedControl.options [ SegmentedControl.option "en" "English", SegmentedControl.option "nb" "Norsk" ]
                        , SegmentedControl.selected (Locale.toCode lang)
                        , SegmentedControl.onChange UseLocale
                        , SegmentedControl.settings settings
                        ]
                    ]
                ]
            }
        ]
