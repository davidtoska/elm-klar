module Fmt exposing (dateTime, day, due, priorityTone, slaTone, statusTone)

{-| Showing the server's moments (`Time.Posix`, read by `Api.moment`) and the tones of the badges.
-}

import Api.Tickets as Api
import Klar.Date as Date
import Klar.Format as Format
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Tone)
import Time


dateTime : Settings -> Time.Posix -> String
dateTime settings moment =
    Format.dateTime (Settings.locale settings) (Settings.zone settings) moment


{-| A bucket of a report as a chart's axis writes it: the day ("2026-11-10") as "10 Nov" or
"10. nov.", the month ("2026-11") with its year.
-}
day : Locale -> String -> String
day l key =
    case ( Date.fromIso key, Date.fromIso (key ++ "-01") ) of
        ( Just date, _ ) ->
            Format.dateShort l date

        ( Nothing, Just first ) ->
            Format.monthYear l first

        _ ->
            key


{-| The due time of the clock that runs, as a moment: how much is left, or how late it is, is
the SLA chip's to say, which counts working time. A finished or waiting ticket has none.
-}
due : Settings -> Api.Ticket -> String
due settings ticket =
    case ( ticket.slaInfo.running, ticket.slaInfo.dueAt ) of
        ( True, Just moment ) ->
            dateTime settings moment

        _ ->
            "–"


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
