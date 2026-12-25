module Page.Profile exposing (Model, Msg, init, update, view)

{-| The profile of the signed-in user (S22, part of screen 28): the name, and the password with the
current one asked for. The server refuses a wrong current password and one under 10 characters.
-}

import Api
import Copy.Admin as A
import Html exposing (Html)
import Html.Events
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.PasswordInput as PasswordInput
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ui exposing (Effect(..))


type alias Model =
    { name : String
    , nameFailure : Maybe Api.Failure
    , nameSaved : Bool
    , nameBusy : Bool
    , current : PasswordInput.State
    , next : PasswordInput.State
    , passwordFailure : Maybe Api.Failure
    , passwordSaved : Bool
    , passwordBusy : Bool
    , keys : Api.Keys
    }


type Msg
    = GotName (Result Api.Failure String)
    | NameChanged String
    | SaveName
    | NameDone (Result Api.Failure String)
    | CurrentMsg PasswordInput.Msg
    | NextMsg PasswordInput.Msg
    | SavePassword
    | PasswordDone (Result Api.Failure ())


init : String -> ( Model, Cmd Msg )
init seed =
    ( { name = ""
      , nameFailure = Nothing
      , nameSaved = False
      , nameBusy = False
      , current = PasswordInput.init "profile-current"
      , next = PasswordInput.init "profile-new"
      , passwordFailure = Nothing
      , passwordSaved = False
      , passwordBusy = False
      , keys = Api.initKeys (seed ++ "-profile")
      }
    , Ui.get "/api/session" (Decode.at [ "user", "name" ] Decode.string) GotName
    )


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        GotName (Ok name) ->
            ( { model | name = name }, Cmd.none, NoEffect )

        GotName (Err failure) ->
            ( model, Cmd.none, unauthorized failure )

        NameChanged v ->
            ( { model | name = v, nameFailure = Nothing, nameSaved = False }, Cmd.none, NoEffect )

        SaveName ->
            if model.nameBusy || model.passwordBusy then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( key, keys ) =
                        Api.takeKey model.keys
                in
                ( { model | keys = keys, nameFailure = Nothing, nameSaved = False, nameBusy = True }
                , Api.requestIn (Settings.locale settings)
                    { method = "PUT"
                    , path = "/api/session/profile"
                    , key = key
                    , body = Just (Encode.object [ ( "name", Encode.string model.name ) ])
                    , decoder = Decode.oneOf [ Decode.field "name" Decode.string, Decode.succeed (String.trim model.name) ]
                    , toMsg = NameDone
                    }
                , NoEffect
                )

        NameDone (Ok name) ->
            ( { model | name = name, nameSaved = True, nameBusy = False, keys = Api.settleKey (Ok ()) model.keys }, Cmd.none, Renamed name )

        NameDone (Err failure) ->
            ( { model | nameFailure = Just failure, nameBusy = False, keys = Api.settleKey (Err failure) model.keys }, Cmd.none, unauthorized failure )

        CurrentMsg inner ->
            let
                ( state, cmd ) =
                    PasswordInput.update inner model.current
            in
            ( { model | current = state, passwordFailure = Nothing, passwordSaved = False }, Cmd.map CurrentMsg cmd, NoEffect )

        NextMsg inner ->
            let
                ( state, cmd ) =
                    PasswordInput.update inner model.next
            in
            ( { model | next = state, passwordFailure = Nothing, passwordSaved = False }, Cmd.map NextMsg cmd, NoEffect )

        SavePassword ->
            if model.nameBusy || model.passwordBusy then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( key, keys ) =
                        Api.takeKey model.keys
                in
                ( { model | keys = keys, passwordFailure = Nothing, passwordSaved = False, passwordBusy = True }
                , Api.requestIn (Settings.locale settings)
                    { method = "POST"
                    , path = "/api/session/password"
                    , key = key
                    , body =
                        Just
                            (Encode.object
                                [ ( "current", Encode.string (PasswordInput.value model.current) )
                                , ( "new", Encode.string (PasswordInput.value model.next) )
                                ]
                            )
                    , decoder = Decode.succeed ()
                    , toMsg = PasswordDone
                    }
                , NoEffect
                )

        PasswordDone (Ok ()) ->
            ( { model
                | passwordSaved = True
                , passwordBusy = False
                , current = PasswordInput.clear model.current
                , next = PasswordInput.clear model.next
                , keys = Api.settleKey (Ok ()) model.keys
              }
            , Cmd.none
            , NoEffect
            )

        PasswordDone (Err failure) ->
            ( { model | passwordFailure = Just failure, passwordBusy = False, keys = Api.settleKey (Err failure) model.keys }, Cmd.none, unauthorized failure )


unauthorized : Api.Failure -> Effect
unauthorized failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        problem failure field =
            failure |> Maybe.andThen (Api.fieldMessage field)

        refused id failure fields =
            case failure of
                Just f ->
                    if List.any (\field -> Api.fieldMessage field f /= Nothing) fields then
                        Html.text ""

                    else
                        Alert.view [ Alert.tone Theme.Danger, Alert.id id, Alert.settings settings ] (Api.explain locale f)

                Nothing ->
                    Html.text ""

        saved id shown =
            if shown then
                Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id id, Alert.settings settings ] (A.profileSaved locale)

            else
                Html.text ""
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = A.profile locale, subtitle = "", back = Nothing, actions = [], badges = [] }
        , Card.view [ Card.title (A.nameLabel locale), Card.headingLevel 2 ]
            [ enterSaves SaveName
                [ TextInput.view
                    [ TextInput.id "profile-name"
                    , TextInput.label (A.nameLabel locale)
                    , TextInput.value model.name
                    , TextInput.onInput NameChanged
                    , TextInput.errorMaybe (problem model.nameFailure "name")
                    , TextInput.settings settings
                    ]
                , saved "profile-name-saved" model.nameSaved
                , refused "profile-name-failed" model.nameFailure [ "name" ]
                , Button.view [ Button.primary, Button.submit, Button.id "profile-save-name", Button.loading model.nameBusy, Button.settings settings ] (A.save locale)
                ]
            ]
        , Card.view [ Card.title (A.passwordLabel locale), Card.headingLevel 2 ]
            [ enterSaves SavePassword
                [ PasswordInput.view CurrentMsg
                    [ PasswordInput.label (A.profileCurrent locale)
                    , PasswordInput.currentPassword
                    , PasswordInput.settings settings
                    , PasswordInput.errorMaybe (problem model.passwordFailure "current")
                    ]
                    model.current
                , PasswordInput.view NextMsg
                    [ PasswordInput.label (A.profileNew locale)
                    , PasswordInput.newPassword
                    , PasswordInput.settings settings
                    , PasswordInput.strengthMeter
                    , PasswordInput.errorMaybe (problem model.passwordFailure "new")
                    ]
                    model.next
                , saved "profile-password-saved" model.passwordSaved
                , refused "profile-password-failed" model.passwordFailure [ "current", "new" ]
                , Button.view [ Button.primary, Button.submit, Button.id "profile-save-password", Button.loading model.passwordBusy, Button.settings settings ] (A.save locale)
                ]
            ]
        ]


{-| The fields of one card as a form of their own, so that Enter in any of them saves.
-}
enterSaves : Msg -> List (Html Msg) -> Html Msg
enterSaves save fields =
    Html.form [ Html.Events.onSubmit save ] [ Layout.stack [ Layout.gap 3 ] fields ]
