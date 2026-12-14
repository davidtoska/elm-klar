module Page.SignIn exposing (Form, Msgs, empty, view)

{-| The sign-in screen: the form, the error and the demo buttons. The messages are Main's.
-}

import Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.PasswordInput as PasswordInput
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


type alias Msgs msg =
    { email : String -> msg
    , password : PasswordInput.Msg -> msg
    , submit : msg
    , demo : String -> String -> msg
    }


view : Settings -> Msgs msg -> Maybe String -> Form -> Html msg
view settings msgs notice form =
    let
        l =
            Settings.locale settings

        demo role address password =
            Button.view [ Button.secondary, Button.small, Button.id ("demo-" ++ role), Button.onClick (msgs.demo address password), Button.disabled form.pending, Button.settings settings ]
                (Copy.signInAs l role)
    in
    Layout.container [ Layout.maxWidth 440, Layout.padding 32 ]
        [ Layout.stack [ Layout.gap 16 ]
            [ Text.title Copy.appName
            , Text.secondary (Copy.signInLead l)
            , notice |> Maybe.map (Alert.view [ Alert.tone Theme.Info, Alert.settings settings ]) |> Maybe.withDefault (Html.text "")
            , form.message |> Maybe.map (Alert.view [ Alert.tone Theme.Danger, Alert.title (Copy.signInFailed l), Alert.settings settings ]) |> Maybe.withDefault (Html.text "")
            , Card.view [ Card.title (Copy.signIn l) ]
                [ Html.form [ Attr.novalidate True ]
                    [ Layout.stack [ Layout.gap 12 ]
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
            , Card.view [ Card.title (Copy.demoHint l), Card.headingLevel 2 ]
                [ Layout.stack [ Layout.gap 8 ]
                    [ demo "agent" "agent@helpdesk.test" "helpdesk-agent-1"
                    , demo "lead" "lead@helpdesk.test" "helpdesk-lead-1"
                    , demo "admin" "admin@helpdesk.test" "helpdesk-admin-1"
                    ]
                ]
            ]
        ]
