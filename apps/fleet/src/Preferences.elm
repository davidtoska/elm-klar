module Preferences exposing (Saving, answered, ask, fromBrowser, fromFlags, idle, withSession)

{-| Where the settings come from: the page's flags (`boot.js`) and the session answer.
-}

import Api exposing (User)
import Json.Decode as D
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.Theme as Theme


{-| The settings of somebody who has chosen nothing: the browser's language chooses between Norwegian and
English, and so does the server for that person.
-}
fromBrowser : D.Value -> Settings.Settings
fromBrowser flags =
    let
        locale =
            D.decodeValue (D.field "language" D.string) flags
                |> Result.toMaybe
                |> Maybe.andThen Locale.fromCode
                |> Maybe.withDefault Locale.default
    in
    Settings.default |> Settings.withTheme Theme.teal |> Settings.withLocale locale


{-| The flags are `{ seed, language, preferences }`: `preferences` is the text `encodePreferences` wrote last
time, for the sign-in page, or null on a first visit. The decoder never fails.
-}
fromFlags : D.Value -> Settings.Settings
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


{-| The save on the server: one at a time, so that an older choice can never land after a newer one.
A choice made while a save is out waits for its answer.
-}
type Saving
    = Idle
    | Sending
    | SendingOld


idle : Saving
idle =
    Idle


{-| A new choice: the next state, and whether to send now.
-}
ask : Saving -> ( Saving, Bool )
ask saving =
    if saving == Idle then
        ( Sending, True )

    else
        ( SendingOld, False )


{-| The answer came: the next state, and whether a newer choice is to be sent.
-}
answered : Saving -> ( Saving, Bool )
answered saving =
    if saving == SendingOld then
        ( Sending, True )

    else
        ( Idle, False )


{-| What the session answer sets: the server's zone and clock, and the person's saved preferences. What the
person has not chosen is as the browser has it (`fromBrowser`), not as the last person at this machine chose
it: the server words its messages in the browser's language for them.
-}
withSession : Settings.Settings -> User -> Settings.Settings -> Settings.Settings
withSession browser user settings =
    let
        zoned =
            settings
                |> Settings.withZone user.zone
                |> Settings.withNow user.now
                |> Settings.withLocale (Settings.locale browser)
                |> Settings.withMode (Settings.mode browser)
                |> Settings.withDensity (Settings.density browser)
    in
    D.decodeValue (Settings.preferencesDecoder zoned) user.preferences |> Result.withDefault zoned
