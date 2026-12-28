module Clock exposing (browserSettings, initialSettings, offset, shifted, unchosen, zone)

{-| The server's clock in the browser (plan 5.1). The browser's own clock is never used directly:
`offset` is how far the server is ahead of the browser, and `shifted` gives the server's time
from the browser's. Also the settings the page starts with, from the flags.
-}

import Json.Decode as D
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Time


{-| The settings of somebody who has chosen nothing: the language of the browser, on top of the Pulse theme.
-}
browserSettings : D.Value -> Settings
browserSettings flags =
    Settings.default
        |> Settings.withTheme Theme.graphite
        |> Settings.withLocale
            (D.decodeValue (D.field "language" D.string) flags
                |> Result.toMaybe
                |> Maybe.andThen Locale.fromCode
                |> Maybe.withDefault Locale.en
            )


{-| The language, the mode and the density of the browser in place of those of the person before, for the server's
preferences to be laid over: the server words its messages in the browser's language for somebody who has not chosen one.
-}
unchosen : Settings -> Settings -> Settings
unchosen browser settings =
    settings
        |> Settings.withLocale (Settings.locale browser)
        |> Settings.withMode (Settings.mode browser)
        |> Settings.withDensity (Settings.density browser)


{-| The settings of the browser with the preferences kept in `localStorage`, for the page before the sign-in.
-}
initialSettings : D.Value -> Settings
initialSettings flags =
    let
        base =
            browserSettings flags
    in
    D.decodeValue (D.field "preferences" D.string) flags
        |> Result.andThen (D.decodeString (Settings.preferencesDecoder base))
        |> Result.withDefault base


{-| Server now minus browser now, in milliseconds.
-}
offset : Time.Posix -> Time.Posix -> Int
offset serverNow browserNow =
    Time.posixToMillis serverNow - Time.posixToMillis browserNow


shifted : Int -> Time.Posix -> Time.Posix
shifted ms browserNow =
    Time.millisToPosix (Time.posixToMillis browserNow + ms)


{-| A zone from the offsets the server lists (the moment each starts, in ms, and the minutes).
Daylight saving changes are inside the list, so no time zone database is needed.
-}
zone : List { at : Int, minutes : Int } -> Time.Zone
zone steps =
    case List.sortBy .at steps of
        [] ->
            Time.utc

        first :: _ ->
            Time.customZone first.minutes
                (List.map (\step -> { start = step.at // 60000, offset = step.minutes }) (List.sortBy (\s -> -s.at) steps))
