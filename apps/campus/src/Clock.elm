module Clock exposing (Clock, apply, fromSession, label, now, offset, startSettings, zone)

{-| The server's clock and the school's zone (plan 3.3). The browser's own date is never used
for "today": the offset between the server's time and the browser's is kept, and the zone is
built from the offset changes the server sends, so everyone sees school time.
-}

import Api.Session exposing (Session)
import Json.Decode as Decode
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Time


type alias Clock =
    { zone : Time.Zone
    , offset : Int
    }


{-| The clock of a session: `nowMs` of the server minus the browser's time at that moment
(`browserNow`).
-}
fromSession : Time.Posix -> Session -> Clock
fromSession browserNow session =
    { zone = schoolZone session
    , offset = session.nowMs - Time.posixToMillis browserNow
    }


{-| The zone's name and the school's time now, for the top bar.
-}
label : Settings -> Session -> String
label settings session =
    case Settings.now settings of
        Just at ->
            session.zoneName ++ " " ++ Settings.time settings at

        Nothing ->
            session.zoneName


{-| The settings a session starts with: the stored preferences, and the browser's (`Flags.browser`) for what the
person has not chosen, not what the last person at this machine chose. A guardian who has stored none gets
the language the school has on record for them (`guardians.language`).
-}
startSettings : Settings -> Session -> Settings -> Settings
startSettings browser session settings =
    let
        base =
            settings
                |> Settings.withLocale (session.language |> Maybe.andThen Locale.fromCode |> Maybe.withDefault (Settings.locale browser))
                |> Settings.withMode (Settings.mode browser)
                |> Settings.withDensity (Settings.density browser)
    in
    -- stored preferences win over the school's record; the decoder accepts null and then changes nothing
    Decode.decodeValue (Settings.preferencesDecoder base) session.preferences
        |> Result.withDefault base


{-| The first era is the offset before any change; the rest are the changes, oldest first.
`Time.customZone` wants the changes newest first, with their start in minutes; it applies an
era from the minute after its start, so the start is the minute of the change minus one.
-}
schoolZone : Session -> Time.Zone
schoolZone session =
    case session.eras of
        first :: changes ->
            Time.customZone first.offsetMinutes
                (changes
                    |> List.reverse
                    |> List.map (\era -> { start = era.startMs // 60000 - 1, offset = era.offsetMinutes })
                )

        [] ->
            Time.utc


zone : Clock -> Time.Zone
zone clock =
    clock.zone


offset : Clock -> Int
offset clock =
    clock.offset


{-| The server's time for a browser time.
-}
now : Clock -> Time.Posix -> Time.Posix
now clock browserNow =
    Time.millisToPosix (Time.posixToMillis browserNow + clock.offset)


{-| The settings with the school's zone and the server's time as "now"; unchanged without a clock.
-}
apply : Maybe Clock -> Time.Posix -> Settings -> Settings
apply maybeClock browserNow settings =
    case maybeClock of
        Just clock ->
            settings |> Settings.withZone clock.zone |> Settings.withNow (now clock browserNow)

        Nothing ->
            settings
