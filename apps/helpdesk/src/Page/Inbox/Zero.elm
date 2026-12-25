module Page.Inbox.Zero exposing (takeNextId, view)

{-| The empty inbox: nothing waits for a reply, and the way on.
-}

import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Settings as Settings exposing (Settings)


{-| The button takes the focus when the last ticket is answered.
-}
takeNextId : String
takeNextId =
    "inbox-take-next-empty"


view : Settings -> msg -> Bool -> Html msg
view settings takeNext mayTake =
    let
        l =
            Settings.locale settings
    in
    EmptyState.view
        [ EmptyState.title (Copy.p l "Innboksen er tom" "Inbox zero")
        , EmptyState.description
            (if mayTake then
                Copy.p l "Ta neste sak fra køene dine." "Take the next ticket from your queues."

             else
                Copy.p l "Ingen saker i denne visningen." "No tickets in this view."
            )
        , EmptyState.actions
            (if mayTake then
                [ Button.view [ Button.primary, Button.id takeNextId, Button.onClick takeNext, Button.settings settings ] (Copy.p l "Ta neste (x)" "Take next (x)") ]

             else
                []
            )
        , EmptyState.settings settings
        ]
