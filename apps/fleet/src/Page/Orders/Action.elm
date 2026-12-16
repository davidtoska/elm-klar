module Page.Orders.Action exposing (Action(..), all, verb)

{-| The four bulk actions of the orders list, as the server's `POST /api/orders/bulk` names them.
-}


type Action
    = SetDueOn
    | SetPriority
    | Hold
    | Cancel


all : List Action
all =
    [ SetDueOn, SetPriority, Hold, Cancel ]


verb : Action -> String
verb action =
    case action of
        SetDueOn ->
            "setDueOn"

        SetPriority ->
            "setPriority"

        Hold ->
            "hold"

        Cancel ->
            "cancel"
