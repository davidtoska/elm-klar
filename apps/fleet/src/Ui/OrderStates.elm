module Ui.OrderStates exposing (view)

{-| The order's states drawn as a diagram with the current one marked. No `onTransition`:
several moves follow the route or need input, so the moves are buttons in the page header.
-}

import Context exposing (Context)
import Copy
import Copy.OrderPage as Words
import Html exposing (Html)
import Klar.StateMachine as Machine


view : Context -> String -> Html msg
view ctx current =
    let
        state id terminal =
            { id = id, label = Copy.status ctx.locale id, terminal = terminal }

        move from to =
            { from = from, to = to, event = to, label = Words.moveName ctx.locale from to }
    in
    Machine.view [ Machine.settings ctx.settings, Machine.id "order-states" ]
        { states =
            [ state "new" False
            , state "planned" False
            , state "dispatched" False
            , state "out" False
            , state "delivered" True
            , state "failed" False
            , state "on_hold" False
            , state "returned" True
            , state "cancelled" True
            ]
        , transitions =
            [ move "new" "planned"
            , move "planned" "dispatched"
            , move "dispatched" "out"
            , move "out" "delivered"
            , move "out" "failed"
            , move "failed" "new"
            , move "failed" "returned"
            , move "new" "on_hold"
            , move "on_hold" "new"
            , move "new" "cancelled"
            ]
        , current = current
        }
