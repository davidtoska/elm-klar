module Page.Incident.Status exposing (Action(..), actionName, card, eventId, machine, machineFrom)

{-| The state of an incident as a machine: what may follow each state, and the card that draws it.
-}

import Context exposing (Context)
import Copy.Incidents as Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings
import Klar.StateMachine as Machine
import Page.Incident.Cards as Cards


type Action
    = Ack
    | Mitigate
    | Resolve


actionName : Action -> String
actionName action =
    case action of
        Ack ->
            "ack"

        Mitigate ->
            "mitigate"

        Resolve ->
            "resolve"


machine : Locale -> String -> Machine.Machine String Action
machine l current =
    let
        state id =
            { id = id, label = Copy.statusName l id, terminal = id == "resolved" }

        tr from to action =
            { from = from, to = to, event = action, label = Copy.transition l (actionName action) }
    in
    { states = List.map state [ "triggered", "acknowledged", "mitigated", "resolved" ]
    , transitions =
        [ tr "triggered" "acknowledged" Ack
        , tr "acknowledged" "mitigated" Mitigate
        , tr "triggered" "resolved" Resolve
        , tr "acknowledged" "resolved" Resolve
        , tr "mitigated" "resolved" Resolve
        ]
    , current = current
    }


machineId : String
machineId =
    "incident-machine"


{-| The id of the button for an action in a state, where a dialog returns the focus.
-}
eventId : Locale -> Action -> String -> String
eventId l action status =
    Machine.eventId machineId action (machine l status)


{-| The narrowest window, in pixels, that draws the machine.
-}
machineFrom : Int
machineFrom =
    1200


{-| KLAR GAP: the event buttons of StateMachine run out of their state's box when the box is narrower than the text
("Acknowledge → Acknowledged"), so a window under 1200 px gets the state in words and its actions as plain buttons.
The ids are the machine's, so a dialog finds its opener in both.
-}
card : Context -> { busy : Bool, asButtons : Bool, onAction : Action -> msg } -> String -> Html msg
card ctx config status =
    let
        l =
            Settings.locale ctx.settings

        allowed =
            ctx.can "incident.respond"

        current =
            machine l status

        button t =
            Button.view
                [ Button.id (eventId l t.event status)
                , Button.secondary
                , Button.disabled config.busy
                , Button.onClick (config.onAction t.event)
                , Button.settings ctx.settings
                ]
                t.label
    in
    Card.view [ Card.title (Copy.stateHeading l), Card.headingLevel 2 ]
        [ if config.asButtons then
            Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignCenter ]
                (Badge.view [ Badge.tone (Cards.tone status), Badge.dot, Badge.settings ctx.settings ] (Copy.statusName l status)
                    :: (if allowed then
                            current.transitions |> List.filter (.from >> (==) status) |> List.map button

                        else
                            []
                       )
                )

          else
            Machine.view
                ([ Machine.id machineId, Machine.settings ctx.settings ]
                    ++ (if allowed && not config.busy then
                            [ Machine.onTransition config.onAction ]

                        else
                            []
                       )
                )
                current
        ]
