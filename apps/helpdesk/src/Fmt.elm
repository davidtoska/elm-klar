module Fmt exposing (dateTime, due, posix, priorityTone, slaTone, statusTone)

{-| Reading the server's times (UTC, `2026-12-01T12:00:00Z`) and the tones of the badges.
-}

import Klar.Date as Date
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Tone)
import Time


{-| The moment of a timestamp from the API.
-}
posix : String -> Maybe Time.Posix
posix text =
    let
        number from to =
            String.slice from to text |> String.toInt
    in
    Maybe.map4
        (\day hour minute second ->
            Time.millisToPosix (Time.posixToMillis (Date.toPosix Time.utc day) + ((hour * 3600 + minute * 60 + second) * 1000))
        )
        (Date.fromIso (String.left 10 text))
        (number 11 13)
        (number 14 16)
        (number 17 19)


dateTime : Settings -> String -> String
dateTime settings text =
    case posix text of
        Just moment ->
            Format.dateTime (Settings.locale settings) (Settings.zone settings) moment

        Nothing ->
            text


{-| How long until a due time, or how late it is: "in 2 h", "3 h late".
-}
due : Settings -> String -> String
due settings text =
    case ( posix text, Settings.now settings ) of
        ( Just moment, Just now ) ->
            let
                locale =
                    Settings.locale settings

                minutes =
                    (Time.posixToMillis moment - Time.posixToMillis now) // 60000

                span =
                    Format.duration locale (abs minutes * 60000)
            in
            if minutes >= 0 then
                Locale.pick locale { nb = "om " ++ span, en = "in " ++ span }

            else
                Locale.pick locale { nb = span ++ " over", en = span ++ " late" }

        _ ->
            dateTime settings text


statusTone : String -> Tone
statusTone status =
    case status of
        "new" ->
            Theme.Info

        "open" ->
            Theme.Primary

        "pending" ->
            Theme.Warning

        "solved" ->
            Theme.Success

        _ ->
            Theme.Neutral


priorityTone : String -> Tone
priorityTone priority =
    case priority of
        "urgent" ->
            Theme.Danger

        "high" ->
            Theme.Warning

        "low" ->
            Theme.Neutral

        _ ->
            Theme.Info


slaTone : String -> Tone
slaTone sla =
    case sla of
        "breached" ->
            Theme.Danger

        "missed" ->
            Theme.Danger

        "atRisk" ->
            Theme.Warning

        "met" ->
            Theme.Success

        _ ->
            Theme.Neutral
