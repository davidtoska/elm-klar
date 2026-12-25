module Page.Inbox.Row exposing (Before, describe, meta, staysIn, summary)

{-| The words of the inbox: a row's summary and end fact, and the sentence of the toast
after a change.
-}

import Api.Inbox as Inbox
import Api.Tickets as Api
import Copy
import Fmt
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Ui


{-| What Undo puts back: the fields a triage key changes.
-}
type alias Before =
    { status : String, assigneeId : Maybe Int, waitingOn : String, snoozing : Bool }


describe : Locale -> Before -> Api.Ticket -> String
describe l before ticket =
    let
        name =
            Copy.p l "Sak #" "Ticket #" ++ String.fromInt ticket.id
    in
    if ticket.status /= before.status then
        name ++ ": " ++ Copy.statusName l ticket.status ++ "."

    else if ticket.assigneeId /= before.assigneeId then
        case ticket.assignee of
            Just who ->
                name ++ Copy.p l (" er tildelt " ++ who ++ ".") (" assigned to " ++ who ++ ".")

            Nothing ->
                name ++ Copy.p l " er ikke tildelt lenger." " is unassigned."

    else if not before.snoozing then
        name ++ Copy.p l ": svaret er sendt." ": reply sent."

    else
        name ++ Copy.p l " er utsatt i ett døgn. Utsettelse stopper ikke SLA-klokken." " is snoozed for a day. Snoozing does not pause the SLA."


{-| The row's summary, a plain string in a fixed order with the state word first:
SLA, whose turn it is, customer, organisation, priority, and Draft when I have one.
-}
summary : Settings -> Inbox.Item -> String
summary settings item =
    let
        l =
            Settings.locale settings

        ticket =
            item.ticket

        turn =
            if item.awaiting == "agent" then
                Copy.p l "Kunden venter" "Customer waiting"

            else
                Copy.p l "Venter på kunden" "Waiting on customer"
    in
    String.join " · "
        ([ Tuple.second (Ui.slaCell settings ticket), turn, ticket.customer, ticket.org, Copy.priorityName l ticket.priority ]
            ++ (if item.hasDraft then
                    [ Copy.p l "Utkast" "Draft" ]

                else
                    []
               )
        )


{-| The fact at the end of the row: the priority, by its colour and its word (the SLA leads
the summary).
-}
meta : Settings -> Api.Ticket -> { text : String, tone : Maybe Theme.Tone }
meta settings ticket =
    { text = Copy.priorityName (Settings.locale settings) ticket.priority, tone = Just (Fmt.priorityTone ticket.priority) }


{-| Whether a ticket as it is now still belongs in a view of the inbox, for the person `me`. A
saved view is the server's to say.
-}
staysIn : String -> Int -> Api.Detail -> Bool
staysIn view me detail =
    let
        ticket =
            detail.ticket

        awaitingAgent =
            ticket.status
                == "new"
                || (detail.messages
                        |> List.filter (\m -> not m.internal && m.authorKind /= "system")
                        |> List.reverse
                        |> List.head
                        |> Maybe.map (\m -> m.authorKind == "customer")
                        |> Maybe.withDefault False
                   )

        mine =
            ticket.assigneeId == Just me
    in
    List.member ticket.status [ "new", "open", "pending" ]
        && (case view of
                "needsReply" ->
                    mine && awaitingAgent && ticket.status /= "pending"

                "mine" ->
                    mine

                "unassigned" ->
                    ticket.assigneeId == Nothing && ticket.status /= "pending"

                _ ->
                    True
           )
