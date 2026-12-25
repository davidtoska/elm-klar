module Ui exposing (clock, errorRateText, eventText, neighbour, statusBadge, statusTone, tierBadge, timeText)

{-| View helpers several pages share: status badges and numbers written for the person's language.
-}

import Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Format as Format
import Klar.Markdown as Markdown
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Time


{-| The row that takes the focus when the row with this key goes away: the next one, or the one before the last.
-}
neighbour : (a -> key) -> key -> List a -> Maybe a
neighbour toKey key rows =
    case rows of
        a :: b :: rest ->
            if toKey a == key then
                Just b

            else if toKey b == key then
                Just (List.head rest |> Maybe.withDefault a)

            else
                neighbour toKey key (b :: rest)

        _ ->
            Nothing


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "outage" ->
            Theme.Danger

        "degraded" ->
            Theme.Warning

        "maintenance" ->
            Theme.Info

        _ ->
            Theme.Success


statusBadge : Settings -> String -> Html msg
statusBadge settings status =
    Badge.view [ Badge.tone (statusTone status), Badge.dot, Badge.settings settings ] (Copy.statusName (Settings.locale settings) status)


tierBadge : Settings -> Int -> Html msg
tierBadge settings tier =
    Badge.view [ Badge.tone Theme.Neutral, Badge.outline, Badge.settings settings ] (Copy.tierName (Settings.locale settings) tier)


{-| The words of a timeline event on one line. A note and a public update are Markdown, whose marks are not words.
-}
eventText : { event | kind : String, body : String } -> String
eventText event =
    if List.member event.kind [ "note", "update" ] then
        Markdown.plainText (Markdown.parse event.body)

    else
        event.body


{-| The error rate is a percent number (0 to 100).
-}
errorRateText : Settings -> Float -> String
errorRateText settings rate =
    Format.decimal (Settings.locale settings) 2 rate ++ " %"


{-| A moment in the person's zone, with the zone's own clock (the server's `now` decides what "today" is).
-}
timeText : Settings -> Time.Posix -> String
timeText settings posix =
    Settings.dateTime settings posix


{-| A line's moment to the millisecond in the person's zone, `14:03:07.042`: logs need what `Settings.time` leaves out.
-}
clock : Settings -> Time.Posix -> String
clock settings posix =
    let
        zone =
            Settings.zone settings

        pad width n =
            String.padLeft width '0' (String.fromInt n)
    in
    pad 2 (Time.toHour zone posix)
        ++ ":"
        ++ pad 2 (Time.toMinute zone posix)
        ++ ":"
        ++ pad 2 (Time.toSecond zone posix)
        ++ "."
        ++ pad 3 (Time.toMillis zone posix)
