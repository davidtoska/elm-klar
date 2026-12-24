module Page.SignIn exposing (Model, Msg, idle, init, update, view)

{-| The signed-out page: the demo people, and the form to sign in or register.
-}

import Api exposing (User)
import Context exposing (Out(..))
import Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PasswordInput as PasswordInput
import Klar.Remote exposing (Problem)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ui


type alias Model =
    { registering : Bool
    , name : String
    , email : String
    , password : PasswordInput.State
    , problem : Maybe String
    , busy : Bool
    }


type Msg
    = SetRegistering Bool
    | Name String
    | Email String
    | PasswordMsg PasswordInput.Msg
    | Submit
    | Demo String
    | Got (Result Problem User)


init : Model
init =
    { registering = False
    , name = ""
    , email = ""
    , password = PasswordInput.init "auth-password"
    , problem = Nothing
    , busy = False
    }


{-| The form after a sign-out: what was typed stays, nothing is on its way.
-}
idle : Model -> Model
idle model =
    { model | busy = False }


update : { zoneName : String, locale : Locale.Locale } -> Msg -> Model -> ( Model, Cmd Msg, List Context.Out )
update env msg model =
    case msg of
        SetRegistering registering ->
            ( { model | registering = registering, problem = Nothing }, Cmd.none, [] )

        Name text ->
            ( { model | name = text }, Cmd.none, [] )

        Email text ->
            ( { model | email = text }, Cmd.none, [] )

        PasswordMsg m ->
            let
                ( password, cmd ) =
                    PasswordInput.update m model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd, [] )

        Demo email ->
            ( { model | busy = True, problem = Nothing }, Api.demoLogin email Got, [] )

        Submit ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                ( { model | busy = True, problem = Nothing }
                , if model.registering then
                    Api.register { name = model.name, email = model.email, password = PasswordInput.value model.password, timeZone = env.zoneName } Got

                  else
                    Api.login { email = model.email, password = PasswordInput.value model.password } Got
                , []
                )

        Got (Ok user) ->
            ( { model | busy = False, password = PasswordInput.clear model.password }, Cmd.none, [ SignedInAs user ] )

        Got (Err problem) ->
            ( { model | busy = False, problem = Just (Api.message env.locale problem) }, Cmd.none, [] )


view : Settings -> List User -> Model -> Html Msg
view settings demoUsers model =
    let
        l =
            Settings.locale settings

        heading =
            if model.registering then
                Copy.createAccount l

            else
                Copy.signIn l
    in
    Layout.container [ Layout.maxWidth 440, Layout.padding 8 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Text.title Copy.appName
            , Text.secondary (Copy.tagline l)
            , if List.isEmpty demoUsers then
                Html.text ""

              else
                Card.view [ Card.title (Copy.tryItAs l), Card.subtitle (Copy.demoPeople l) ]
                    [ Layout.stack [ Layout.gap 2 ]
                        (List.map
                            (\u ->
                                Button.view [ Button.settings settings, Button.block, Button.icon Icon.logIn, Button.onClick (Demo u.email), Button.disabled model.busy ]
                                    (u.name ++ " (" ++ u.email ++ ")")
                            )
                            demoUsers
                        )
                    ]
            , Card.view [ Card.title heading ]
                [ Html.form [ Attr.novalidate True, Ui.onSubmit Submit ]
                    [ Layout.stack [ Layout.gap 3 ]
                        ([ SegmentedControl.view
                            [ SegmentedControl.settings settings
                            , SegmentedControl.options [ SegmentedControl.option "login" (Copy.signIn l), SegmentedControl.option "register" (Copy.register l) ]
                            , SegmentedControl.selected
                                (if model.registering then
                                    "register"

                                 else
                                    "login"
                                )
                            , SegmentedControl.onChange (\k -> SetRegistering (k == "register"))
                            , SegmentedControl.label (Copy.account l)
                            , SegmentedControl.labelHidden
                            , SegmentedControl.fullWidth
                            ]
                         ]
                            ++ (if model.registering then
                                    [ TextInput.view [ TextInput.settings settings, TextInput.label (Copy.name l), TextInput.id "auth-name", TextInput.value model.name, TextInput.onInput Name, TextInput.autocomplete "name", TextInput.required ] ]

                                else
                                    []
                               )
                            ++ [ TextInput.view [ TextInput.settings settings, TextInput.label (Copy.email l), TextInput.id "auth-email", TextInput.email, TextInput.value model.email, TextInput.onInput Email, TextInput.autocomplete "email", TextInput.required ]
                               , PasswordInput.view PasswordMsg
                                    [ PasswordInput.label (Copy.password l)
                                    , PasswordInput.onEnter Submit
                                    , if model.registering then
                                        PasswordInput.newPassword

                                      else
                                        PasswordInput.currentPassword
                                    , PasswordInput.hint
                                        (if model.registering then
                                            Copy.passwordHint l

                                         else
                                            ""
                                        )
                                    , PasswordInput.required
                                    ]
                                    model.password
                               , case model.problem of
                                    Just problem ->
                                        Alert.view [ Alert.settings settings, Alert.tone Theme.Danger ] problem

                                    Nothing ->
                                        Html.text ""
                               , Button.view
                                    [ Button.settings settings
                                    , Button.primary
                                    , Button.block
                                    , Button.submit
                                    , Button.loading model.busy
                                    ]
                                    (if model.registering then
                                        Copy.createAccountButton l

                                     else
                                        Copy.signIn l
                                    )
                               ]
                        )
                    ]
                ]
            ]
        ]
