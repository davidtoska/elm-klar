module Ui exposing (errorRateText, statusBadge, statusTone, tierBadge, timeText)

{-| View helpers several pages share: status badges and numbers written for the person's language.
-}

import Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Format as Format
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Time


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
