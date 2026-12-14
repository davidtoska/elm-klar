module Preferences exposing (fromFlags, withSession)

{-| Where the settings come from: the page's flags (`boot.js`) and the session answer.
-}

import Api exposing (User)
import Json.Decode as D
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.Theme as Theme


{-| The flags are `{ seed, language, preferences }`: `preferences` is the text
`encodePreferences` wrote last time, or null on a first visit, when the browser's language
chooses between Norwegian and English. The decoder never fails.
-}
fromFlags : D.Value -> Settings.Settings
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
            Settings.default |> Settings.withTheme Theme.teal |> Settings.withLocale locale
    in
    case D.decodeValue (D.field "preferences" (D.nullable D.string)) flags of
        Ok (Just text) ->
            D.decodeString (Settings.preferencesDecoder base) text |> Result.withDefault base

        _ ->
            base


{-| What the session answer sets: the server's zone and clock, and the person's saved
preferences (an object without the keys leaves the settings as they are).
-}
withSession : User -> Settings.Settings -> Settings.Settings
withSession user settings =
    let
        zoned =
            settings |> Settings.withZone user.zone |> Settings.withNow user.now
    in
    D.decodeValue (Settings.preferencesDecoder zoned) user.preferences |> Result.withDefault zoned
