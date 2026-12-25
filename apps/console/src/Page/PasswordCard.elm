module Page.PasswordCard exposing (Model, Msg, init, update, view)

{-| The change-password card of the Profile page (E2). The organisation's minimum length is
the server's to judge: a short password comes back as an error on the field.
-}

import Api
import Context exposing (Context, Out(..))
import Copy.Security as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.PasswordInput as PasswordInput
import Klar.Settings as Settings
import Klar.Theme as Theme


type alias Model =
    { current : PasswordInput.State
    , new : PasswordInput.State
    , busy : Bool
    , errors : Dict String String
    , keys : Api.Keys
    }


type Msg
    = CurrentMsg PasswordInput.Msg
    | NewMsg PasswordInput.Msg
    | Submit
    | Done (Result Api.Failure ())


init : Model
init =
    { current = PasswordInput.init "profile-current-password"
    , new = PasswordInput.init "profile-new-password"
    , busy = False
    , errors = Dict.empty
    , keys = Api.initKeys
    }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        CurrentMsg inner ->
            let
                ( state, cmd ) =
                    PasswordInput.update inner model.current
            in
            ( { model | current = state }, Cmd.map CurrentMsg cmd, [] )

        NewMsg inner ->
            let
                ( state, cmd ) =
                    PasswordInput.update inner model.new
            in
            ( { model | new = state }, Cmd.map NewMsg cmd, [] )

        Submit ->
            let
                ( key, keys ) =
                    Api.takeKey context.keySeed model.keys
            in
            ( { model | busy = True, keys = keys, errors = Dict.empty }
            , Api.request
                { locale = Settings.locale context.settings
                , method = "POST"
                , path = "/api/profile/password"
                , key = key
                , body = Just (Encode.object [ ( "current", Encode.string (PasswordInput.value model.current) ), ( "new", Encode.string (PasswordInput.value model.new) ) ])
                , decoder = Decode.succeed ()
                , toMsg = Done
                }
            , []
            )

        Done result ->
            let
                settled =
                    { model | busy = False, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok () ->
                    ( { settled | current = PasswordInput.clear model.current, new = PasswordInput.clear model.new }
                    , Cmd.none
                    , [ Notify Theme.Success (Texts.passwordChanged (Settings.locale context.settings)) ]
                    )

                Err failure ->
                    if failure.status == 401 then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else
                        ( { settled | errors = failure.fields }, Cmd.none, Context.refused [ ( "current", "profile-current-password" ), ( "new", "profile-new-password" ) ] failure )


view : Context -> Model -> Html Msg
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.changePassword locale) ]
        [ Layout.stack [ Layout.gap 3, Layout.id "profile-password" ]
            [ PasswordInput.view CurrentMsg
                [ PasswordInput.label (Texts.currentPassword locale)
                , PasswordInput.currentPassword
                , PasswordInput.errorMaybe (Dict.get "current" model.errors)
                , PasswordInput.settings context.settings
                ]
                model.current
            , PasswordInput.view NewMsg
                [ PasswordInput.label (Texts.newPassword locale)
                , PasswordInput.newPassword
                , PasswordInput.strengthMeter
                , PasswordInput.errorMaybe (Dict.get "new" model.errors)
                , PasswordInput.onEnter Submit
                , PasswordInput.settings context.settings
                ]
                model.new
            , Layout.row []
                [ Button.view [ Button.primary, Button.id "profile-password-save", Button.loading model.busy, Button.onClick Submit, Button.settings context.settings ] (Texts.changePassword locale) ]
            ]
        ]
