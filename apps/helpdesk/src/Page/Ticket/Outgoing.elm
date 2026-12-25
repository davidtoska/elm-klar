module Page.Ticket.Outgoing exposing (Send(..), Written, draft, reply)

{-| What the reply box sends: the text of a draft, and a reply with the status to set after it.
-}

import Api.Kb
import Json.Encode as E


{-| What was written, and on which ticket: a refusal may arrive when another one is open.
-}
type alias Written =
    { ticketId : Int, body : String, internal : Bool }


{-| What the main part and the items of the split button send: the status after sending.
`Default` sets none (a macro's status still applies).
-}
type Send
    = Default
    | AndPending
    | AndSolve
    | AndKeepOpen


draft : Written -> E.Value
draft text =
    E.object [ ( "body", E.string text.body ), ( "internal", E.bool text.internal ) ]


{-| The reply: with the id of the last message seen, so the server can refuse when others wrote
since, or with `force` to send anyway.
-}
reply :
    { send : Send, force : Bool, lastMessageId : Int, solveAnyway : Bool, macroId : Maybe Int, attachments : List Int }
    -> Written
    -> E.Value
reply how text =
    let
        status =
            case how.send of
                Default ->
                    []

                AndPending ->
                    [ ( "status", E.string "pending" ), ( "waitingOn", E.string "customer" ) ]

                AndSolve ->
                    [ ( "status", E.string "solved" ) ]

                AndKeepOpen ->
                    [ ( "status", E.string "open" ) ]

        macro =
            case how.macroId of
                Just id ->
                    [ ( "macroId", E.int id ) ]

                Nothing ->
                    []

        articles =
            if text.internal then
                []

            else
                [ ( "articleIds", E.list E.int (Api.Kb.linkedIn text.body) ) ]

        seen =
            if how.force then
                [ ( "force", E.bool True ) ]

            else if how.lastMessageId > 0 then
                [ ( "lastMessageId", E.int how.lastMessageId ) ]

            else
                []
    in
    E.object
        ([ ( "body", E.string text.body )
         , ( "internal", E.bool text.internal )
         , ( "solveAnyway", E.bool how.solveAnyway )
         , ( "attachmentIds", E.list E.int how.attachments )
         ]
            ++ status
            ++ macro
            ++ articles
            ++ seen
        )
