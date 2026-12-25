module Ui exposing (slaCell, slaChip, slaColumn)

{-| View helpers several pages share. The SLA chip is one badge everywhere: words first,
the tone only helps.
-}

import Api.Tickets as Api
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Locale exposing (Locale)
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


{-| The tone and the words of a ticket's chip.
-}
slaCell : Settings -> Api.Ticket -> ( Tone, String )
slaCell =
    worded Sla.chip


{-| The same for a table column that is named "SLA (working time)".
-}
slaColumn : Settings -> Api.Ticket -> ( Tone, String )
slaColumn =
    worded Sla.cell


worded : (Locale -> Int -> Sla.Sla -> Sla.Chip) -> Settings -> Api.Ticket -> ( Tone, String )
worded chipOf settings ticket =
    let
        chip =
            chipOf (Settings.locale settings) (Sla.elapsedSince (Settings.now settings) ticket.slaInfo) ticket.slaInfo
    in
    ( chip.tone, chip.text )
