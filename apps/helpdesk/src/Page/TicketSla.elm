module Page.TicketSla exposing (view)

{-| The SLA card of the ticket page: the plan, the chip, and the first-response and
resolution clocks with their due times and a progress bar. Business minutes are the
server's; the bar shows how much of the time between creation and the due time has gone.
-}

import Api.Tickets as Api
import Copy.Sla as Copy
import Fmt
import Html exposing (Html)
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Progress as Progress
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Sla
import Time
import Ui


view : Settings -> Api.Ticket -> Html msg
view settings ticket =
    let
        l =
            Settings.locale settings

        sla =
            ticket.slaInfo

        chip =
            Sla.chip l (Sla.elapsedSince (Settings.now settings) sla) sla
    in
    Card.view [ Card.title (Copy.cardTitle l), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ DescriptionList.view [ DescriptionList.settings settings ]
                ([ DescriptionList.text (Copy.plan l)
                    (if sla.planName == "" then
                        "–"

                     else
                        sla.planName
                    )
                 , DescriptionList.text (Copy.calendar l)
                    (if sla.calendarName == "" then
                        "–"

                     else
                        sla.calendarName
                    )
                 , DescriptionList.html "SLA" (Ui.slaChip settings ticket)
                 , DescriptionList.text (Copy.clockName l sla.clock)
                    (if sla.running then
                        Copy.running l ++ ": " ++ chip.text

                     else
                        Copy.stopped l
                    )
                 , DescriptionList.text (Copy.dueAt l)
                    (sla.dueAt |> Maybe.map (Fmt.dateTime settings) |> Maybe.withDefault "–")
                 ]
                    ++ (case sla.resumesAt of
                            Just at ->
                                [ DescriptionList.text (Copy.resumesAt l) (Fmt.dateTime settings at) ]

                            Nothing ->
                                []
                       )
                    ++ (if sla.pausedMinutes > 0 || Sla.paused sla then
                            [ DescriptionList.text (Copy.pausedFor l) (Sla.workingTime l sla.pausedMinutes) ]

                        else
                            []
                       )
                )
            , clock settings { name = Copy.clockName l "firstResponse", done = Copy.answeredAt l, open = Copy.notAnswered l, paused = False } ticket.createdAt ticket.firstResponseDueAt ticket.firstRespondedAt
            , clock settings { name = Copy.clockName l "resolution", done = Copy.solvedAt l, open = Copy.notSolved l, paused = Sla.paused sla } ticket.createdAt ticket.resolutionDueAt ticket.resolvedAt
            ]
        ]


{-| One clock: a bar from the creation to the due time. While the clock waits for the customer
the stored due time is not the one it will have, so the bar gives way to a sentence.
-}
clock : Settings -> { name : String, done : String, open : String, paused : Bool } -> Time.Posix -> Time.Posix -> Maybe Time.Posix -> Html msg
clock settings words start due stoppedAt =
    let
        l =
            Settings.locale settings

        span =
            toFloat (Time.posixToMillis due - Time.posixToMillis start)

        until =
            case ( stoppedAt, Settings.now settings ) of
                ( Just at, _ ) ->
                    Just at

                ( Nothing, Just now ) ->
                    Just now

                _ ->
                    Nothing

        percent =
            case until of
                Just at ->
                    if span <= 0 then
                        100

                    else
                        100 * toFloat (Time.posixToMillis at - Time.posixToMillis start) / span

                Nothing ->
                    0

        state =
            case stoppedAt of
                Just at ->
                    words.done ++ " " ++ Fmt.dateTime settings at

                Nothing ->
                    words.open

        tone =
            if percent >= 100 then
                Progress.tone Theme.Danger

            else if percent >= 80 then
                Progress.tone Theme.Warning

            else
                Progress.tone Theme.Success
    in
    if words.paused then
        Layout.stack [ Layout.gap 1 ]
            [ Text.strong (words.name ++ ": " ++ words.open)
            , Text.muted (Copy.dueWhilePaused l)
            ]

    else
        Progress.view
            [ Progress.label (words.name ++ ": " ++ Copy.due l (Fmt.dateTime settings due))
            , Progress.value percent
            , Progress.valueText state
            , Progress.showValue
            , tone
            , Progress.settings settings
            ]
