module Page.SignIn exposing (Form, Msg, empty, update, view)

{-| The sign-in screen: the form, the error and the demo buttons. It owns the form; a
successful sign-in comes back to Main as the signed-in user.
-}

import Api
import Api.Session as Session
import Copy
import Copy.Session as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme


type alias Form =
    { email : String
    , password : PasswordInput.State
    , errors : Dict String String
    , message : Maybe String
    , pending : Bool
    }


empty : Form
empty =
    { email = "", password = PasswordInput.init "sign-in-password", errors = Dict.empty, message = Nothing, pending = False }


type Msg
    = EmailInput String
    | PasswordMsg PasswordInput.Msg
    | Submit
    | Demo String String
    | SignedInAs (Result Remote.Problem Session.User)


{-| A submit while one is in flight is ignored: Enter in the password field and the
button both send `Submit`.
-}
update : Locale -> Msg -> Form -> ( Form, Cmd Msg, Maybe Session.User )
update l msg form =
    let
        signIn address password =
            Api.query l "/api/session" (E.object [ ( "email", E.string address ), ( "password", E.string password ) ]) Session.session SignedInAs
    in
    case msg of
        EmailInput value ->
            ( { form | email = value, errors = Dict.remove "email" form.errors }, Cmd.none, Nothing )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner form.password
            in
            ( { form | password = password }, Cmd.map PasswordMsg cmd, Nothing )

        Submit ->
            if form.pending then
                ( form, Cmd.none, Nothing )

            else
                ( { form | pending = True, errors = Dict.empty, message = Nothing }, signIn form.email (PasswordInput.value form.password), Nothing )

        Demo address password ->
            ( { form | email = address, pending = True, errors = Dict.empty, message = Nothing }, signIn address password, Nothing )

        SignedInAs (Ok user) ->
            ( empty, Cmd.none, Just user )

        SignedInAs (Err error) ->
            ( { form | pending = False, errors = KlarApi.fields error, message = Just (Api.message l error) }, Cmd.none, Nothing )


{-| The demo users come from `/api/demo-users` (the route exists only with `--demo`); none
listed, no demo card.
-}
view : Settings -> Maybe String -> List Session.DemoUser -> Form -> Html Msg
view settings notice demoUsers form =
    let
        msgs =
            { email = EmailInput, password = PasswordMsg, submit = Submit, demo = Demo }

        l =
            Settings.locale settings

        demo user =
            Button.view
                [ Button.secondary
                , Button.small
                , Button.id ("demo-" ++ (String.split "@" user.email |> List.head |> Maybe.withDefault user.role))
                , Button.onClick (msgs.demo user.email user.password)
                , Button.disabled form.pending
                , Button.settings settings
                ]
                (Copy.signInAs l user.name user.role)
    in
    Layout.container [ Layout.maxWidth 440, Layout.padding 8 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Text.title Copy.appName
            , Text.secondary (Copy.signInLead l)
            , notice |> Maybe.map (Alert.view [ Alert.tone Theme.Info, Alert.settings settings ]) |> Maybe.withDefault (Html.text "")
            , form.message |> Maybe.map (Alert.view [ Alert.tone Theme.Danger, Alert.title (Copy.signInFailed l), Alert.settings settings ]) |> Maybe.withDefault (Html.text "")
            , Card.view [ Card.title (Copy.signIn l) ]
                [ Html.form [ Attr.novalidate True ]
                    [ Layout.stack [ Layout.gap 3 ]
                        [ TextInput.view
                            [ TextInput.id "sign-in-email"
                            , TextInput.label (Copy.email l)
                            , TextInput.email
                            , TextInput.autocomplete "username"
                            , TextInput.value form.email
                            , TextInput.onInput msgs.email
                            , TextInput.onEnter msgs.submit
                            , TextInput.errorMaybe (Dict.get "email" form.errors)
                            , TextInput.autofocus
                            , TextInput.settings settings
                            ]
                        , PasswordInput.view msgs.password
                            [ PasswordInput.label (Copy.password l)
                            , PasswordInput.onEnter msgs.submit
                            , PasswordInput.settings settings
                            ]
                            form.password
                        , Button.view
                            [ Button.primary, Button.id "sign-in-submit", Button.onClick msgs.submit, Button.loading form.pending, Button.settings settings ]
                            (if form.pending then
                                Copy.signingIn l

                             else
                                Copy.signIn l
                            )
                        ]
                    ]
                ]
            , if List.isEmpty demoUsers then
                Html.text ""

              else
                Card.view [ Card.title (Copy.demoHint l), Card.headingLevel 2 ]
                    [ Layout.stack [ Layout.gap 2 ] (List.map demo demoUsers) ]
            ]
        ]
