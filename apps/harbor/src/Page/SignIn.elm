module Page.SignIn exposing (Credentials, Model, Msg, clearPassword, demoUsersOf, hidePassword, init, request, update, view)

{-| Sign-in: organisation, email and password, and the demo users that fill the form.
Main sends the session request when `update` hands back credentials.
-}

import Api exposing (DemoUser, Failure, User)
import Copy
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme


type alias Model =
    { email : String
    , password : PasswordInput.State
    , demoUsers : List DemoUser
    , organization : Select.State String
    }


type alias Credentials =
    { email : String, password : String, org : String }


type Msg
    = EmailInput String
    | PasswordMsg PasswordInput.Msg
    | DemoUsersReply (Result Failure (List DemoUser))
    | PickDemoUser DemoUser
    | OrganizationMsg (Select.Msg String)
    | Login


init : ( Model, Cmd Msg )
init =
    ( { email = ""
      , password = PasswordInput.init "login-password"
      , demoUsers = []
      , organization = Select.init "login-organization" |> Select.setValue (Just "harbor")
      }
    , Api.get "demo-users" Api.demoUsersDecoder DemoUsersReply
    )


{-| The session request for the credentials.
-}
request : Credentials -> (Result Failure User -> msg) -> Cmd msg
request credentials toMsg =
    Api.post "session" (E.object [ ( "email", E.string credentials.email ), ( "password", E.string credentials.password ), ( "org", E.string credentials.org ) ]) Api.userDecoder toMsg


{-| The demo users the sign-in page loaded (empty without `--demo`).
-}
demoUsersOf : Model -> List DemoUser
demoUsersOf model =
    model.demoUsers


{-| The password is hidden again while the sign-in request runs.
-}
hidePassword : Model -> Model
hidePassword model =
    { model | password = PasswordInput.hide model.password }


{-| A refused sign-in keeps the address; the password is cleared.
-}
clearPassword : Model -> Model
clearPassword model =
    { model | password = PasswordInput.clear model.password }


update : Msg -> Model -> ( Model, Cmd Msg, Maybe Credentials )
update msg model =
    case msg of
        EmailInput value ->
            ( { model | email = value }, Cmd.none, Nothing )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd, Nothing )

        DemoUsersReply result ->
            ( { model | demoUsers = Result.withDefault [] result }, Cmd.none, Nothing )

        PickDemoUser user ->
            ( { model
                | email = user.email
                , organization = Select.setValue (Just user.organisation) model.organization
              }
            , Cmd.none
            , Nothing
            )

        OrganizationMsg inner ->
            let
                ( organization, cmd ) =
                    Select.update inner model.organization
            in
            ( { model | organization = organization }, Cmd.map OrganizationMsg cmd, Nothing )

        Login ->
            ( model
            , Cmd.none
            , Just
                { email = String.trim model.email
                , password = PasswordInput.value model.password
                , org = Select.value model.organization |> Maybe.withDefault "harbor"
                }
            )


view : Settings -> Remote User -> Model -> Html Msg
view settings actor model =
    let
        locale =
            Settings.locale settings
    in
    Settings.scope settings
        [ Layout.container [ Layout.maxWidth 840, Layout.padding 12 ]
            [ Layout.stack [ Layout.gap 8 ]
                [ Layout.row [ Layout.gap 3 ] [ Icon.sized Icon.Huge Icon.layers, Text.title "Harbor" ]
                , Text.lead "Clear commitments. Connected operations."
                , Text.paragraph "From the first customer request to the final delivery. A shared workspace for the people who make work happen."
                , Card.view [ Card.title (Copy.yourWorkspace locale), Card.subtitle (Copy.syntheticData locale) ]
                    [ Select.view OrganizationMsg [ Select.label (Copy.organization locale), Select.options [ Select.option "harbor" "Harbor Supply", Select.option "cove" "Cove Equipment" ], Select.settings settings ] model.organization
                    , TextInput.view
                        [ TextInput.id "login-email"
                        , TextInput.label (Copy.email locale)
                        , TextInput.value model.email
                        , TextInput.onInput EmailInput
                        , TextInput.onEnter Login
                        , TextInput.autocomplete "username"
                        , TextInput.settings settings
                        ]
                    , PasswordInput.view PasswordMsg
                        [ PasswordInput.label (Copy.password locale)
                        , PasswordInput.currentPassword
                        , PasswordInput.onEnter Login
                        , PasswordInput.settings settings
                        ]
                        model.password
                    , case actor of
                        Remote.Failed problem ->
                            Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (Remote.detail (Settings.locale settings) problem |> Maybe.withDefault "Sign in to continue.")

                        _ ->
                            Html.text ""
                    , Button.view [ Button.primary, Button.onClick Login, Button.loading (Remote.isLoading actor), Button.id "sign-in", Button.settings settings ] (Copy.signIn locale)
                    ]
                , demoUsersView locale model
                , Text.caption "All people, documents and transactions are fictional. Persona selection is a local demo feature; permissions are checked by the Go service on every request."
                ]
            ]
        ]


demoUsersView : Locale -> Model -> Html Msg
demoUsersView locale model =
    let
        selected =
            Select.value model.organization |> Maybe.withDefault "harbor"
    in
    if List.isEmpty model.demoUsers then
        Html.text ""

    else
        Card.view [ Card.title (Copy.demoUsers locale), Card.subtitle "Choose one to fill in the address. Demo passwords are listed in the README (harbor-<role>-1)." ]
            [ Layout.stack [ Layout.gap 1 ]
                (model.demoUsers
                    |> List.filter (\user -> user.organisation == selected)
                    |> List.map
                        (\user ->
                            ListItem.view
                                [ ListItem.id ("demo-" ++ String.replace "@" "-" user.email)
                                , ListItem.secondary (user.title ++ " · " ++ user.email)
                                , ListItem.onClick (PickDemoUser user)
                                ]
                                (user.name ++ " · " ++ user.role)
                        )
                )
            ]
