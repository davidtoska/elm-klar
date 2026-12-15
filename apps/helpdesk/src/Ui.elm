module Ui exposing (slaCell, slaChip)

{-| View helpers several pages share. The SLA chip is one badge everywhere: words first,
the tone only helps.
-}

import Api.Tickets as Api
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Tone)
import Sla


slaChip : Settings -> Api.Ticket -> Html msg
slaChip settings ticket =
    let
        ( tone, text ) =
            slaCell settings ticket
    in
    Badge.status tone ("SLA: " ++ text)


{-| The tone and the words of a ticket's chip, for a table cell.
-}
slaCell : Settings -> Api.Ticket -> ( Tone, String )
slaCell settings ticket =
    let
        chip =
            Sla.chip (Settings.locale settings) (Sla.elapsedSince (Settings.now settings) ticket.slaInfo) ticket.slaInfo
    in
    ( chip.tone, chip.text )
