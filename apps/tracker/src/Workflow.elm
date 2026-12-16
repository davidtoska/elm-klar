module Workflow exposing (Event(..), toMachine)

{-| A project's workflow as the machine the issue page draws. Pure: no view, no requests.

In a strict project the events are the transitions out of the current status, named as the
workflow names them ("Start work"). In a free project every other status can be reached, so the
machine offers one "Move to <name>" event per other status (at most 11 arrows, not 132); the
status control is then the main way to move.

-}

import Api exposing (Status, Transition)
import Klar.Locale as Locale exposing (Locale)
import Klar.StateMachine exposing (Machine)


type Event
    = MoveTo String


toMachine :
    Locale
    -> { mode : String, statuses : List Status, transitions : List Transition, current : String }
    -> Machine String Event
toMachine locale { mode, statuses, transitions, current } =
    let
        states =
            List.map (\s -> { id = s.key, label = s.name, terminal = False }) statuses

        nameOf key =
            List.filter (\s -> s.key == key) statuses |> List.head |> Maybe.map .name |> Maybe.withDefault key

        arrows =
            if mode == "strict" then
                transitions
                    |> List.filter (\t -> t.from == current)
                    |> List.map (\t -> { from = t.from, to = t.to, event = MoveTo t.to, label = t.name })

            else
                statuses
                    |> List.filter (\s -> s.key /= current)
                    |> List.map
                        (\s ->
                            { from = current
                            , to = s.key
                            , event = MoveTo s.key
                            , label = Locale.pick locale { en = "Move to " ++ nameOf s.key, nb = "Flytt til " ++ nameOf s.key }
                            }
                        )
    in
    { states = states, transitions = arrows, current = current }
