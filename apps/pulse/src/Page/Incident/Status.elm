module Page.Incident.Status exposing (Action(..), actionName, card, eventId, machine, machineId)

{-| The state of an incident as a machine: what may follow each state, and the card that draws it.
-}

import Context exposing (Context)
import Copy.Catalogue exposing (needsPermission)
import Copy.Incidents as Copy
import Html exposing (Html)
import Klar.Card as Card
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings
import Klar.StateMachine as Machine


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


card : Context -> { busy : Bool, onAction : Action -> msg } -> String -> Html msg
card ctx config status =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view [ Card.title (Copy.stateHeading l), Card.headingLevel 2 ]
        [ Machine.view
            ([ Machine.id machineId, Machine.settings ctx.settings ]
                ++ (if not (ctx.can "incident.respond") then
                        -- the buttons are not enabled, and say why
                        Machine.onTransition config.onAction
                            :: List.map (\action -> Machine.notAllowed action (needsPermission l "incident.respond")) [ Ack, Mitigate, Resolve ]

                    else if config.busy then
                        []

                    else
                        [ Machine.onTransition config.onAction ]
                   )
            )
            (machine l status)
        ]
