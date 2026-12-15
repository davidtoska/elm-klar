module Preferences exposing (choose, fromSession, zoneOf)

{-| The person's language, mode, density, theme and zone: what the server keeps for them
(`fromSession`) and what they choose on the Appearance page (`choose`). Main applies the result
and saves it; this module only computes the settings.
-}

import Json.Decode as Decode
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Time


{-| `"utc"` is UTC; anything else is the browser's own zone.
-}
zoneOf : String -> Time.Zone -> Time.Zone
zoneOf zoneKey browser =
    if zoneKey == "utc" then
        Time.utc

    else
        browser


{-| The settings and the zone key the server keeps for this person.
-}
fromSession : Decode.Value -> Time.Zone -> Settings -> ( Settings, String )
fromSession preferences browser settings =
    let
        zoneKey =
            Decode.decodeValue (Decode.field "zone" Decode.string) preferences |> Result.withDefault "browser"

        themed =
            case Decode.decodeValue (Decode.field "theme" Decode.string) preferences |> Result.toMaybe |> Maybe.andThen Theme.fromKey of
                Just theme ->
                    Settings.withTheme theme settings

                Nothing ->
                    settings
    in
    ( Decode.decodeValue (Settings.preferencesDecoder themed) preferences
        |> Result.withDefault themed
        |> Settings.withZone (zoneOf zoneKey browser)
    , zoneKey
    )


{-| One choice (key and value, as the server names them) applied to the settings.
-}
choose : String -> String -> Time.Zone -> Settings -> Settings
choose key value browser settings =
    case key of
        "locale" ->
            Locale.fromCode value |> Maybe.map (\locale -> Settings.withLocale locale settings) |> Maybe.withDefault settings

        "mode" ->
            Theme.modeFromKey value |> Maybe.map (\mode -> Settings.withMode mode settings) |> Maybe.withDefault settings

        "density" ->
            case value of
                "compact" ->
                    Settings.withDensity Theme.Compact settings

                "comfortable" ->
                    Settings.withDensity Theme.Comfortable settings

                _ ->
                    Settings.withDensity Theme.Normal settings

        "theme" ->
            Theme.fromKey value |> Maybe.map (\theme -> Settings.withTheme theme settings) |> Maybe.withDefault settings

        "zone" ->
            Settings.withZone (zoneOf value browser) settings

        _ ->
            settings
