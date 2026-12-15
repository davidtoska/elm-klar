module Fmt exposing (dateTime, due, nextDue, priorityTone, slaTone, statusTone)

{-| Showing the server's moments (`Time.Posix`, read by `Api.moment`) and the tones of the badges.
-}

import Api.Tickets as Api
import Klar.Format as Format
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Tone)
import Time


dateTime : Settings -> Time.Posix -> String
dateTime settings moment =
    Format.dateTime (Settings.locale settings) (Settings.zone settings) moment


{-| How long until a due time, or how late it is: "in 2 h", "3 h late".
-}
due : Settings -> Time.Posix -> String
due settings moment =
    case Settings.now settings of
        Just now ->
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

        Nothing ->
            dateTime settings moment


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


{-| The next time that counts for a ticket: the first response while it is unanswered,
then the resolution. A solved or closed ticket has none.
-}
nextDue : Settings -> Api.Ticket -> String
nextDue settings ticket =
    if ticket.status == "solved" || ticket.status == "closed" then
        "—"

    else
        case ticket.firstRespondedAt of
            Nothing ->
                due settings (earlier ticket.firstResponseDueAt ticket.resolutionDueAt)

            Just _ ->
                due settings ticket.resolutionDueAt


earlier : Time.Posix -> Time.Posix -> Time.Posix
earlier a b =
    if Time.posixToMillis a <= Time.posixToMillis b then
        a

    else
        b
