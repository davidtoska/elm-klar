module Page.Inbox.Own exposing (before)

{-| Which part of a newer version of the open ticket the reader made. The answer to a save also
carries what others did since the page last asked, and a live update carries nothing else: only
the reader's own change moves the queue on and can be undone.
-}

import Api.Tickets as Api
import Page.Inbox.Row as Row
import Page.Ticket
import Page.Ticket.Outgoing as Outgoing


{-| What the ticket was before the reader's change, as the toast and its Undo need it, or
`Nothing` when the message brought no change of the reader's to its status, its assignee or its
public replies. `was` is the ticket pane before the message.
-}
before : Int -> Page.Ticket.Msg -> Page.Ticket.State -> Api.Detail -> Api.Detail -> Maybe Row.Before
before me msg was old new =
    let
        from =
            Row.beforeOf old.ticket

        now =
            Row.beforeOf new.ticket

        mine { status, assignee } =
            { now
                | status =
                    if status then
                        from.status

                    else
                        now.status
                , assigneeId =
                    if assignee then
                        from.assigneeId

                    else
                        now.assigneeId
            }

        unlessSame change =
            if change.status /= now.status || change.assigneeId /= now.assigneeId then
                Just change

            else
                Nothing
    in
    case msg of
        Page.Ticket.ChangeSaved _ _ ->
            unlessSame from

        Page.Ticket.Changed _ _ ->
            unlessSame from

        Page.Ticket.ComposerMsg _ ->
            let
                box =
                    was.composer

                change =
                    mine
                        { -- A first answer opens a new ticket; else the button or the macro says the status.
                          status = box.sending /= Outgoing.Default || box.macro /= Nothing || from.status == "new"
                        , -- A reply can give an unassigned ticket to its author, and to nobody else.
                          assignee = now.assigneeId == Just me
                        }
            in
            if not box.internal && publicReplies new > publicReplies old then
                Just change

            else
                unlessSame change

        Page.Ticket.PropertiesMsg _ ->
            was.properties.sent
                |> Maybe.andThen
                    (\sent ->
                        mine
                            { status = sent.wanted.status /= sent.before.status
                            , assignee = sent.wanted.assignee /= sent.before.assigneeId
                            }
                            |> unlessSame
                    )

        _ ->
            Nothing


publicReplies : Api.Detail -> Int
publicReplies detail =
    List.length (List.filter (\m -> not m.internal && m.authorKind == "agent") detail.messages)
