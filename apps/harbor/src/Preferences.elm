module Preferences exposing (fromFlags, withUser)

{-| Where the settings come from: the page's flags (`boot.js`) and the session answer. The
person's own choices are language, mode and density (`Settings.encodePreferences`).
-}

import Api exposing (User)
import Json.Decode as D
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Zone


{-| The flags are `{ seed, language, preferences }`: `preferences` is the text
`encodePreferences` wrote last time, or null on a first visit, when the browser's language
chooses between Norwegian and English. The decoder never fails.
-}
fromFlags : D.Value -> Settings
fromFlags flags =
    let
        language =
            D.decodeValue (D.field "language" D.string) flags |> Result.withDefault "en"

        locale =
            if List.any (\prefix -> String.startsWith prefix (String.toLower language)) [ "nb", "no", "nn" ] then
                Locale.nb

            else
                Locale.default

        base =
            Settings.default |> Settings.withTheme Theme.ocean |> Settings.withLocale locale
    in
    case D.decodeValue (D.field "preferences" (D.nullable D.string)) flags of
        Ok (Just text) ->
            D.decodeString (Settings.preferencesDecoder base) text |> Result.withDefault base

        _ ->
            base


{-| What the session answer sets: the organisation's zone and the person's saved
preferences (an object without the keys leaves the settings as they are).
-}
withUser : User -> Settings -> Settings
withUser user settings =
    let
        zoned =
            Settings.withZone (Zone.toZone user.zone) settings
    in
    D.decodeValue (Settings.preferencesDecoder zoned) user.preferences |> Result.withDefault zoned
