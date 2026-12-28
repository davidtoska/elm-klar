module Preferences exposing (fromBrowser, fromFlags, withSession)

{-| Where the settings come from: the page's flags (`boot.js`) and the session answer.
-}

import Api exposing (Session)
import Json.Decode as D
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


{-| The settings of somebody who has chosen nothing: the browser's language chooses between Norwegian and
English, and so does the server for that person.
-}
fromBrowser : D.Value -> Settings
fromBrowser flags =
    let
        language =
            D.decodeValue (D.field "language" D.string) flags |> Result.withDefault "en"

        locale =
            if List.any (\prefix -> String.startsWith prefix (String.toLower language)) [ "nb", "no", "nn" ] then
                Locale.nb

            else
                Locale.default
    in
    Settings.default |> Settings.withTheme Theme.indigo |> Settings.withLocale locale


{-| The flags are `{ seed, language, preferences }`: `preferences` is the text
`encodePreferences` wrote last time, for the sign-in page, or null on a first visit. The decoder never fails.
-}
fromFlags : D.Value -> Settings
fromFlags flags =
    let
        base =
            fromBrowser flags
    in
    case D.decodeValue (D.field "preferences" (D.nullable D.string)) flags of
        Ok (Just text) ->
            D.decodeString (Settings.preferencesDecoder base) text |> Result.withDefault base

        _ ->
            base


{-| What the session answer sets: the server's zone and the person's saved preferences. What the person has
not chosen is as the browser has it (`fromBrowser`), not as the last person at this machine chose it: the
server words its refusals in the browser's language for them.
-}
withSession : Settings -> Session -> Settings -> Settings
withSession browser session settings =
    let
        zoned =
            settings
                |> Settings.withZone session.zone
                |> Settings.withLocale (Settings.locale browser)
                |> Settings.withMode (Settings.mode browser)
                |> Settings.withDensity (Settings.density browser)
    in
    D.decodeValue (Settings.preferencesDecoder zoned) session.preferences |> Result.withDefault zoned
