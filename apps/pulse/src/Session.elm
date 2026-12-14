module Session exposing (Context, levelTone, parseTime, roleName, severityTone, statusTone, timeText, tr)

{-| What every page is given: the settings and the signed-in user, and the small helpers
the pages share (texts in English and Norwegian, tones of levels and severities).
-}

import Api exposing (User)
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Time


type alias Context =
    { settings : Settings, user : User }


{-| The English or the Norwegian text, by the language in the settings.
-}
tr : Settings -> String -> String -> String
tr settings en nb =
    if Settings.locale settings == Locale.nb then
        nb

    else
        en


roleName : Settings -> String -> String
roleName settings role =
    case role of
        "admin" ->
            tr settings "Admin" "Administrator"

        "responder" ->
            tr settings "Responder" "Vakthavende"

        _ ->
            tr settings "Viewer" "Leser"


levelTone : String -> Theme.Tone
levelTone level =
    case level of
        "fatal" ->
            Theme.Danger

        "error" ->
            Theme.Danger

        "warn" ->
            Theme.Warning

        "info" ->
            Theme.Info

        _ ->
            Theme.Neutral


severityTone : String -> Theme.Tone
severityTone severity =
    case severity of
        "sev1" ->
            Theme.Danger

        "critical" ->
            Theme.Danger

        "sev2" ->
            Theme.Warning

        "warning" ->
            Theme.Warning

        "sev3" ->
            Theme.Info

        _ ->
            Theme.Neutral


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "investigating" ->
            Theme.Danger

        "identified" ->
            Theme.Warning

        "monitoring" ->
            Theme.Info

        _ ->
            Theme.Success


{-| An RFC 3339 time from the server as the person reads it: date and minutes, UTC.
-}
timeText : String -> String
timeText value =
    String.replace "T" " " (String.left 16 value) ++ " UTC"


{-| An RFC 3339 UTC time (`2026-12-14T09:30:00Z`) as a `Time.Posix`. elm/time has no parser.
-}
parseTime : String -> Maybe Time.Posix
parseTime value =
    let
        num from to =
            String.toInt (String.slice from to value)
    in
    case [ num 0 4, num 5 7, num 8 10, num 11 13, num 14 16, num 17 19 ] of
        [ Just y, Just m, Just d, Just hh, Just mm, Just ss ] ->
            let
                -- days from civil (Howard Hinnant)
                yy =
                    if m <= 2 then
                        y - 1

                    else
                        y

                era =
                    (if yy >= 0 then
                        yy

                     else
                        yy - 399
                    )
                        // 400

                yoe =
                    yy - era * 400

                mp =
                    modBy 12 (m + 9)

                doy =
                    (153 * mp + 2) // 5 + d - 1

                doe =
                    yoe * 365 + yoe // 4 - yoe // 100 + doy

                days =
                    era * 146097 + doe - 719468
            in
            Just (Time.millisToPosix (((days * 86400) + hh * 3600 + mm * 60 + ss) * 1000))

        _ ->
            Nothing
