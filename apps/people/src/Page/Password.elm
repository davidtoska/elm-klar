module Page.Password exposing (Config, Model, Msg, card, firstView, init, title, update)

{-| Choosing a password. In Settings it is a card that asks for the password in use too.
After a sign-in with a one-time password it is the whole page: the server answers nothing
else until the person has a password of their own.
-}

import Api
import Context exposing (Out(..))
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form.Layout as FormLayout
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.PasswordInput as PasswordInput
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


type alias Model =
    { current : PasswordInput.State
    , password : PasswordInput.State
    , again : PasswordInput.State
    , saving : Bool
    , errors : Dict String String
    , problem : Maybe String
    , keys : KlarApi.Keys
    }


type Msg
    = CurrentMsg PasswordInput.Msg
    | PasswordMsg PasswordInput.Msg
    | AgainMsg PasswordInput.Msg
    | Save
    | Saved (KlarApi.Reply ())
    | NoOp


{-| `first` is true after a sign-in with a one-time password.
-}
type alias Config =
    { settings : Settings, first : Bool }


init : KlarApi.Keys -> Model
init keys =
    { current = PasswordInput.init "password-current"
    , password = PasswordInput.init "password-new"
    , again = PasswordInput.init "password-again"
    , saving = False
    , errors = Dict.empty
    , problem = Nothing
    , keys = keys
    }


title : Locale -> String
title locale =
    Locale.pick locale { nb = "Velg ditt eget passord", en = "Choose your own password" }


update : Config -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update config msg model =
    let
        locale =
            Settings.locale config.settings

        t nb en =
            Locale.pick locale { nb = nb, en = en }

        typed field =
            { model | errors = Dict.remove field model.errors, problem = Nothing }
    in
    case msg of
        CurrentMsg inner ->
            let
                ( state, cmd ) =
                    PasswordInput.update inner model.current

                next =
                    typed "current"
            in
            ( if PasswordInput.value state == PasswordInput.value model.current then
                { model | current = state }

              else
                { next | current = state }
            , Cmd.map CurrentMsg cmd
            , []
            )

        PasswordMsg inner ->
            let
                ( state, cmd ) =
                    PasswordInput.update inner model.password

                next =
                    typed "password"
            in
            ( if PasswordInput.value state == PasswordInput.value model.password then
                { model | password = state }

              else
                { next | password = state }
            , Cmd.map PasswordMsg cmd
            , []
            )

        AgainMsg inner ->
            let
                ( state, cmd ) =
                    PasswordInput.update inner model.again

                next =
                    typed "again"
            in
            ( if PasswordInput.value state == PasswordInput.value model.again then
                { model | again = state }

              else
                { next | again = state }
            , Cmd.map AgainMsg cmd
            , []
            )

        Save ->
            let
                password =
                    PasswordInput.value model.password

                errors =
                    [ if not config.first && PasswordInput.value model.current == "" then
                        Just ( "current", t "Skriv passordet du har nå." "Enter the password you have now." )

                      else
                        Nothing
                    , if String.length password < 10 then
                        Just ( "password", t "Bruk minst 10 tegn." "Use at least 10 characters." )

                      else if PasswordInput.value model.again /= password then
                        Just ( "again", t "De to passordene er ikke like." "The two passwords are not the same." )

                      else
                        Nothing
                    ]
                        |> List.filterMap identity
            in
            if model.saving then
                ( model, Cmd.none, [] )

            else if not (List.isEmpty errors) then
                ( { model | errors = Dict.fromList errors, problem = Nothing }, toField (Dict.fromList errors), [] )

            else
                let
                    body =
                        E.object
                            (( "password", E.string password )
                                :: (if config.first then
                                        []

                                    else
                                        [ ( "current", E.string (PasswordInput.value model.current) ) ]
                                   )
                            )

                    ( keys, cmd ) =
                        Api.write locale { method = "PUT", url = "/api/me/password", body = Just body } (D.succeed ()) Saved model.keys
                in
                ( { model
                    | saving = True
                    , errors = Dict.empty
                    , problem = Nothing
                    , keys = keys
                    , current = PasswordInput.hide model.current
                    , password = PasswordInput.hide model.password
                    , again = PasswordInput.hide model.again
                  }
                , cmd
                , []
                )

        Saved reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok () ) ->
                    ( init keys
                    , Cmd.none
                    , Notify Theme.Success (t "Det nye passordet er lagret." "Your new password is saved.")
                        :: (if config.first then
                                [ SignedIn ]

                            else
                                []
                           )
                    )

                ( keys, Err failure ) ->
                    let
                        errors =
                            KlarApi.fields failure
                    in
                    ( { model
                        | saving = False
                        , keys = keys
                        , errors = errors
                        , problem =
                            if Dict.isEmpty errors then
                                Just (Ui.explain locale failure)

                            else
                                Nothing
                      }
                    , toField errors
                    , if KlarApi.sessionEnded failure then
                        [ SessionEnded ]

                      else
                        []
                    )

        NoOp ->
            ( model, Cmd.none, [] )


toField : Dict String String -> Cmd Msg
toField =
    Ui.focusFirst NoOp [ ( "current", "password-current" ), ( "password", "password-new" ), ( "again", "password-again" ) ]


{-| The card in Settings.
-}
card : Settings -> Model -> Html Msg
card settings model =
    let
        t nb en =
            Locale.pick (Settings.locale settings) { nb = nb, en = en }
    in
    Card.view [ Card.title (t "Passord" "Password") ]
        [ fields settings
            (PasswordInput.view CurrentMsg
                [ PasswordInput.label (t "Passordet du har nå" "Current password")
                , PasswordInput.currentPassword
                , PasswordInput.errorMaybe (Dict.get "current" model.errors)
                , PasswordInput.settings settings
                ]
                model.current
            )
            model
        ]


{-| The page after a sign-in with a one-time password.
-}
firstView : { settings : Settings, name : String, signOut : msg, toMsg : Msg -> msg } -> Model -> Html msg
firstView config model =
    let
        locale =
            Settings.locale config.settings
    in
    Ui.centered config.settings
        [ Overlay.host
            { attributes = []
            , overlays = []
            , page =
                [ Layout.stack [ Layout.gap 6 ]
                    [ Layout.row [ Layout.gap 3, Layout.alignCenter ] [ Icon.sized Icon.Huge Icon.users, Text.title (title locale) ]
                    , Text.lead
                        (Locale.pick locale
                            { nb = config.name ++ ", du logget inn med et engangspassord. Velg et passord bare du kjenner, så åpnes People."
                            , en = config.name ++ ", you signed in with a one-time password. Choose one that only you know, and People opens."
                            }
                        )
                    , Html.map config.toMsg (Card.view [] [ fields config.settings (Html.text "") model ])
                    , Layout.row []
                        [ Button.view [ Button.ghost, Button.id "sign-out", Button.icon Icon.logOut, Button.onClick config.signOut, Button.settings config.settings ]
                            (Locale.pick locale { nb = "Logg ut", en = "Sign out" })
                        ]
                    ]
                ]
            }
        ]


fields : Settings -> Html Msg -> Model -> Html Msg
fields settings current model =
    let
        t nb en =
            Locale.pick (Settings.locale settings) { nb = nb, en = en }
    in
    FormLayout.view [ FormLayout.id "password-form", FormLayout.onSubmit Save, FormLayout.saving model.saving, FormLayout.settings settings ]
        [ current
        , PasswordInput.view PasswordMsg
            [ PasswordInput.label (t "Nytt passord" "New password")
            , PasswordInput.hint (t "Minst 10 tegn. Flere ord etter hverandre er lett å huske." "At least 10 characters. A few words in a row are easy to remember.")
            , PasswordInput.newPassword
            , PasswordInput.strengthMeter
            , PasswordInput.errorMaybe (Dict.get "password" model.errors)
            , PasswordInput.settings settings
            ]
            model.password
        , PasswordInput.view AgainMsg
            [ PasswordInput.label (t "Nytt passord en gang til" "New password again")
            , PasswordInput.newPassword
            , PasswordInput.errorMaybe (Dict.get "again" model.errors)
            , PasswordInput.settings settings
            ]
            model.again
        , case model.problem of
            Just text ->
                Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings settings ] text

            Nothing ->
                Html.text ""
        , FormLayout.actions
            [ Button.view [ Button.primary, Button.submit, Button.id "password-save", Button.icon Icon.check, Button.loading model.saving, Button.settings settings ] (t "Lagre passordet" "Save password") ]
        ]
