module Page.Ticket.Header exposing (actions, blockedReason, mode, nextStatus)

{-| The action row of the ticket's header (print, take, pending, solve, reopen) and the reason
a person may not change the ticket. The page gives the messages; the buttons are here.
-}

import Api.Session as Api
import Api.Tickets as Api
import Context exposing (Context)
import Copy
import Copy.Session as Copy
import Copy.Sla
import Copy.Topic
import Dict
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Settings as Settings
import Route exposing (Route(..))


{-| Why this person may not change the ticket, or Nothing: the server's `allowed.update`.
-}
blockedReason : Api.Detail -> Maybe String
blockedReason detail =
    case Dict.get "update" detail.allowed of
        Just allow ->
            if allow.ok then
                Nothing

            else
                Just allow.reason

        Nothing ->
            Just ""


actions : Context -> { assign : msg, pending : String -> msg, status : String -> msg } -> Api.Detail -> List (Html msg)
actions context msgs detail =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        ticket =
            detail.ticket

        mine =
            Just context.user.id == ticket.assigneeId

        finished =
            ticket.status == "solved" || ticket.status == "closed"

        reason =
            blockedReason detail

        locked =
            case reason of
                Just text ->
                    [ Button.disabled True, Button.title text ]

                Nothing ->
                    []
    in
    [ Link.view [ Link.id "print-link", Link.newTab, Link.settings settings ] (Link.internal (Route.href (Print ticket.id))) (Copy.p l "Skriv ut" "Print")
    , if context.can "ticket.merge" && not finished then
        Link.view [ Link.id "merge-link", Link.settings settings ] (Link.internal (Route.href (TicketMerge ticket.id Nothing))) (Copy.p l "Slå sammen" "Merge")

      else
        Html.text ""
    , if mine || finished then
        Html.text ""

      else
        Button.view ([ Button.secondary, Button.id "assign-me", Button.icon Icon.users, Button.onClick msgs.assign, Button.settings settings ] ++ locked) (Copy.assignToMe l)
    , if finished then
        Html.text ""

      else if ticket.status == "pending" then
        Button.view ([ Button.secondary, Button.id "back-to-open", Button.onClick (msgs.status "open"), Button.settings settings ] ++ locked) (Copy.Sla.backToOpen l)

      else
        Layout.row [ Layout.gap 2 ]
            [ Button.view ([ Button.secondary, Button.id "pending-customer", Button.onClick (msgs.pending "customer"), Button.settings settings ] ++ locked) (Copy.Sla.pendingCustomer l)
            , Button.view ([ Button.secondary, Button.id "pending-vendor", Button.onClick (msgs.pending "vendor"), Button.settings settings ] ++ locked) (Copy.Sla.pendingVendor l)
            ]
    , if finished then
        Button.view ([ Button.secondary, Button.id "reopen", Button.onClick (msgs.status "open"), Button.settings settings ] ++ locked) (Copy.reopen l)

      else
        Button.view
            ([ Button.primary, Button.id "solve", Button.icon Icon.shieldCheck, Button.onClick (msgs.status "solved"), Button.settings settings ]
                ++ (if reason == Nothing && ticket.topicId == Nothing then
                        -- S11: a ticket needs a contact reason to be solved; the edit form below sets it.
                        [ Button.disabled True, Button.title (Copy.Topic.chooseBeforeSolving l) ]

                    else
                        locked
                   )
            )
            (Copy.solve l)
    ]


{-| The status a ticket has once someone takes it: a new ticket opens.
-}
nextStatus : Api.Ticket -> String
nextStatus ticket =
    if ticket.status == "new" then
        "open"

    else
        ticket.status


{-| The presence mode: replying while the reply box has text, else viewing.
-}
mode : Bool -> String
mode typing =
    if typing then
        "replying"

    else
        "viewing"
