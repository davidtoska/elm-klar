module Preferences exposing (Saving, answered, ask, chosen, fromFlags, idle, sessionEnded, withSession)

{-| Where the settings come from: the page's flags (`boot.js`) and the session answer.
-}

import Api exposing (Failure, User)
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


{-| Whether the person has saved preferences on the server.
-}
chosen : User -> Bool
chosen user =
    Result.toMaybe (D.decodeValue (D.field "locale" D.string) user.preferences) /= Nothing


{-| The failure of a save that means the session is over.
-}
sessionEnded : Result Failure () -> Maybe Failure
sessionEnded result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just failure

            else
                Nothing

        Ok () ->
            Nothing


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
