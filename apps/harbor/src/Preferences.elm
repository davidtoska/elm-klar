module Preferences exposing (browserLocale, fromFlags, withUser)

{-| Where the settings come from: the page's flags (`boot.js`) and the session answer. The
person's own choices are language, mode and density (`Settings.encodePreferences`).
-}

import Api exposing (User)
import Json.Decode as D
import Klar.Locale as Locale exposing (Locale)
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
        base =
            Settings.default |> Settings.withTheme Theme.ocean |> Settings.withLocale (browserLocale flags)
    in
    case D.decodeValue (D.field "preferences" (D.nullable D.string)) flags of
        Ok (Just text) ->
            D.decodeString (Settings.preferencesDecoder base) text |> Result.withDefault base

        _ ->
            base


{-| The language of the browser, as far as the app speaks it.
-}
browserLocale : D.Value -> Locale
browserLocale flags =
    let
        language =
            D.decodeValue (D.field "language" D.string) flags |> Result.withDefault "en"
    in
    if List.any (\prefix -> String.startsWith prefix (String.toLower language)) [ "nb", "no", "nn" ] then
        Locale.nb

    else
        Locale.default


{-| What the session answer sets: the organisation's zone and the person's saved
preferences (an object without the keys leaves the settings as they are). A person who never chose a
language reads the browser's, as the server does: the settings may still be in the language of the
one who used this tab before.
-}
withUser : Locale -> User -> Settings -> Settings
withUser browser user settings =
    let
        zoned =
            Settings.withZone (Zone.toZone user.zone) settings
    in
    D.decodeValue (Settings.preferencesDecoder zoned) user.preferences
        |> Result.withDefault zoned
        |> (if user.languageChosen then
                identity

            else
                Settings.withLocale browser
           )
