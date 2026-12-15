module RouteState exposing (machine, moves, permission, statuses)

{-| The route's state machine of plan section 3, as the page draws it. The server decides every
move; the diagram only offers the moves the person has the permission for, and an event never
posts by itself: the page asks first (`ConfirmDialog`).

    draft -> published -> loading -> out -> completed
    published -> draft; draft | published -> cancelled

-}

import Copy.Routes as Words
import Klar.Locale exposing (Locale)
import Klar.StateMachine as Machine exposing (Machine)


statuses : List String
statuses =
    [ "draft", "published", "loading", "out", "completed", "cancelled" ]


{-| Every move, as ( from, to ).
-}
moves : List ( String, String )
moves =
    [ ( "draft", "published" )
    , ( "draft", "cancelled" )
    , ( "published", "draft" )
    , ( "published", "loading" )
    , ( "published", "cancelled" )
    , ( "loading", "out" )
    , ( "out", "completed" )
    ]


{-| The permission a move to this state needs: starting and completing need `route.execute`, the
others `route.dispatch`.
-}
permission : String -> String
permission to =
    if to == "out" || to == "completed" then
        "route.execute"

    else
        "route.dispatch"


{-| The machine of a route in this status. `can to` says whether the person may move a route to
`to`; a move they may not make is not in the machine. The event is the target status.
-}
machine : Locale -> String -> (String -> Bool) -> Machine String String
machine locale status can =
    { states =
        List.map
            (\state -> { id = state, label = Words.statusName locale state, terminal = state == "completed" || state == "cancelled" })
            statuses
    , transitions =
        List.filterMap
            (\( from, to ) ->
                if can to then
                    Just { from = from, to = to, event = to, label = Words.moveLabel locale to }

                else
                    Nothing
            )
            moves
    , current = status
    }
