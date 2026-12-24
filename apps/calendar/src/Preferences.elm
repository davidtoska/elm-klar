module Preferences exposing (Config, Model, adopt, choose, init, initialSettings, menuItems, saved, untouch)

{-| Keeping the person's choice of language, mode and density: on screen (`Settings`), in
`localStorage` through the port of `Main` (so the sign-in page already has it) and on the
server (so a new sign-in has it). One save at a time: the server may handle two requests
in either order, so the newest choice goes out when the one in flight is answered. Each
save has a key that is kept until the server answers.
-}

import Api
import Copy.Search as Copy
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Time
import WriteKey


type alias Model =
    { key : WriteKey.State
    , saving : Bool
    , dirty : Bool
    , touched : Bool
    }


{-| What the shell gives: the port that keeps a copy, the clock, whether anyone is
signed in, and how the answer of a save is told.
-}
type alias Config msg =
    { save : String -> Cmd msg
    , now : Time.Posix
    , signedIn : Bool
    , toMsg : Result Api.Failure () -> msg
    }


init : String -> Model
init seed =
    { key = WriteKey.init ("prefs-" ++ seed), saving = False, dirty = False, touched = False }


{-| The kept choices win over the browser's language; text that is not JSON keeps the base.
-}
initialSettings : { a | language : String, preferences : Maybe String } -> Settings
initialSettings flags =
    let
        base =
            Settings.default
                |> Settings.withLocale (Locale.fromCode flags.language |> Maybe.withDefault Locale.default)
    in
    Decode.decodeString (Settings.preferencesDecoder base) (Maybe.withDefault "" flags.preferences)
        |> Result.withDefault base


untouch : Model -> Model
untouch model =
    { model | touched = False }


{-| The server's preferences arrived with the session. A choice made before the answer
is newer than what the server kept.
-}
adopt : Config msg -> Decode.Value -> Settings -> Model -> ( Settings, Cmd msg )
adopt config value settings model =
    let
        chosen =
            if model.touched then
                settings

            else
                Decode.decodeValue (Settings.preferencesDecoder settings) value
                    |> Result.withDefault settings
    in
    ( chosen, config.save (Encode.encode 0 (Settings.encodePreferences chosen)) )


{-| A choice was made: kept on screen by the caller, here sent to the port and, when no
save is in flight, to the server.
-}
choose : Config msg -> Settings -> Model -> ( Model, Cmd msg )
choose config settings model =
    let
        ( next, cmd ) =
            if model.saving then
                ( { model | touched = True, dirty = True }, Cmd.none )

            else
                send config settings { model | touched = True }
    in
    ( next, Cmd.batch [ config.save (Encode.encode 0 (Settings.encodePreferences settings)), cmd ] )


send : Config msg -> Settings -> Model -> ( Model, Cmd msg )
send config settings model =
    if config.signedIn then
        let
            preferences =
                Settings.encodePreferences settings

            ( key, writeKey ) =
                WriteKey.for "api/preferences" preferences (WriteKey.start (Time.posixToMillis config.now) model.key)
        in
        ( { model | key = key, saving = True, dirty = False }
        , Api.putPreferences writeKey preferences config.toMsg
        )

    else
        ( model, Cmd.none )


{-| The server answered; a newer choice that waited goes out now.
-}
saved : Config msg -> Settings -> Result Api.Failure () -> Model -> ( Model, Cmd msg )
saved config settings result model =
    let
        next =
            case result of
                Err failure ->
                    -- A refused value is not sent again; a lost answer keeps its key for the next try.
                    if failure.status == 0 || failure.status == -1 then
                        { model | saving = False }

                    else
                        { model | saving = False, key = WriteKey.confirm model.key }

                Ok () ->
                    { model | saving = False, key = WriteKey.confirm model.key }
    in
    if next.dirty then
        send config settings next

    else
        ( next, Cmd.none )


menuItems : ((Settings -> Settings) -> msg) -> Settings -> List (Menu.Item msg)
menuItems toMsg settings =
    let
        on =
            { locale = toMsg << Settings.withLocale
            , mode = toMsg << Settings.withMode
            , density = toMsg << Settings.withDensity
            }
    in
    menuEntries on settings


menuEntries : { locale : Locale.Locale -> msg, mode : Theme.Mode -> msg, density : Theme.Density -> msg } -> Settings -> List (Menu.Item msg)
menuEntries on settings =
    let
        locale =
            Settings.locale settings

        mode =
            Settings.mode settings

        density =
            Settings.density settings
    in
    Menu.heading (Copy.language locale)
        :: List.map (\( value, name ) -> Menu.radioItem name (locale == value) (on.locale value)) [ ( Locale.en, Copy.english ), ( Locale.nb, Copy.norwegian ) ]
        ++ [ Menu.separator, Menu.heading (Copy.mode locale) ]
        ++ List.map (\( value, name ) -> Menu.radioItem name (mode == value) (on.mode value)) [ ( Theme.Light, Copy.light locale ), ( Theme.Dark, Copy.dark locale ), ( Theme.System, Copy.system locale ) ]
        ++ [ Menu.separator, Menu.heading (Copy.density locale) ]
        ++ List.map (\( value, name ) -> Menu.radioItem name (density == value) (on.density value)) [ ( Theme.Compact, Copy.compact locale ), ( Theme.Normal, Copy.normal locale ), ( Theme.Comfortable, Copy.comfortable locale ) ]
