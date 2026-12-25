module Page.Ticket.StatusFlow exposing (id, view)

{-| The status flow of a ticket: the five states and the moves between them, as buttons for the
person who may make them.
-}

import Copy
import Copy.Properties as Props
import Html exposing (Html)
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.StateMachine as Machine


type Event
    = Move String


{-| The DOM id of the flow, which takes the focus when a pressed move is done.
-}
id : String
id =
    "ticket-status"


view : Settings -> (String -> msg) -> Bool -> String -> Html msg
view settings toMsg locked current =
    Machine.view
        ([ Machine.id id, Machine.settings settings ]
            ++ (if locked then
                    []

                else
                    [ Machine.onTransition (\(Move to) -> toMsg to) ]
               )
        )
        (machine (Settings.locale settings) current)


machine : Locale -> String -> Machine.Machine String Event
machine l current =
    let
        state code =
            { id = code, label = Copy.statusName l code, terminal = code == "closed" }

        move from to =
            { from = from, to = to, event = Move to, label = Props.moveTo l from to }
    in
    { states = List.map state [ "new", "open", "pending", "solved", "closed" ]
    , transitions =
        [ move "new" "open"
        , move "open" "pending"
        , move "open" "solved"
        , move "pending" "open"
        , move "pending" "solved"
        , move "solved" "open"
        , move "solved" "closed"
        ]
    , current = current
    }
