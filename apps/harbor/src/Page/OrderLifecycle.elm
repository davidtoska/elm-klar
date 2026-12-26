module Page.OrderLifecycle exposing (view)

{-| The side panel of an order: its fulfilment states and the events that move it. An event is the id
of the order action that does it; pressing one opens that action, and an event the role or the state
does not offer is shown blocked with the reason. All of them wait while a form is open or the lines
have unsaved changes.
-}

import Api.Records exposing (Detail)
import Command
import Context exposing (Context)
import Copy.Find
import Copy.Order as O
import Copy.Status as Status
import Html exposing (Html)
import Klar.Card as Card
import Klar.StateMachine as Machine
import Klar.Text as Text


view : Context -> { a | command : Command.Msg -> msg, refresh : msg } -> Bool -> Detail -> String -> Html msg
view ctx config locked detail fulfilment =
    let
        locale =
            ctx.locale

        state id =
            { id = id, label = Status.name locale id, terminal = List.member id [ "closed", "cancelled" ] }

        event from to id label =
            { from = from, to = to, event = id, label = label }

        offered id =
            List.any (\a -> a.id == id) detail.actions

        transitions =
            [ event "draft" "confirmed" "confirm" (O.event locale "confirm")
            , event "on hold" "confirmed" "release-credit" (O.event locale "release-credit")
            , event "confirmed" "fulfilling" "shipment" (O.event locale "shipment")
            , event "confirmed" "cancelled" "cancel-remainder" (O.event locale "cancel-remainder")
            , event "fulfilling" "cancelled" "cancel-remainder" (O.event locale "cancel-remainder")
            ]

        blocked =
            transitions
                |> List.map .event
                |> List.filterMap
                    (\id ->
                        if not (offered id) then
                            Just (Machine.notAllowed id (O.unavailable locale))

                        else if locked then
                            Just (Machine.notAllowed id (Copy.Find.unsaved locale))

                        else
                            Nothing
                    )

        press id =
            case List.filter (\a -> a.id == id) detail.actions of
                action :: _ ->
                    config.command (Command.OpenAction action)

                [] ->
                    config.refresh
    in
    Card.view [ Card.title (O.lifecycle locale), Card.id "order-lifecycle" ]
        [ Text.caption (O.lifecycleHint locale)
        , Machine.view (Machine.id "order-machine" :: Machine.settings ctx.settings :: Machine.onTransition press :: blocked)
            { states = List.map state [ "draft", "confirmed", "on hold", "fulfilling", "fulfilled", "closed", "cancelled" ]
            , transitions = transitions
            , current = fulfilment
            }
        ]
