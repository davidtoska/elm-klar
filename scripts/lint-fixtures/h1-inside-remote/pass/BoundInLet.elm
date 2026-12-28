module BoundInLet exposing (inline, view)

import Html
import Klar.PageHeader as PageHeader
import Klar.RemoteView as RemoteView


view model =
    let
        content =
            RemoteView.view [] model.order viewOrder

        top =
            header model
    in
    Html.div [] [ top, header model, content ]


inline model =
    let content = RemoteView.view [] model.order viewOrder in Html.div [] [ header model, content ]


piped model =
    RemoteView.view [] model.order viewOrder
        |> (\content -> Html.div [] [ header model, content ])


chosen model =
    if model.ready then
        RemoteView.view [] model.order viewOrder

    else
        header model


header model =
    PageHeader.view [ PageHeader.title "Orders" ]


viewOrder order =
    [ Html.text order.name ]
