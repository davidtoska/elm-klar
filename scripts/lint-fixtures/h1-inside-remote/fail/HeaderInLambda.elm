module HeaderInLambda exposing (view)

import Html
import Klar.PageHeader as PageHeader
import Klar.RemoteView as RemoteView


view model =
    let
        content =
            RemoteView.view []
                model.order
            <|
                \order ->
                    let
                        note =
                            Html.text "], in"
                    in
                    if order.open then
                        [ note ]

                    else
                        note :: [ header order ]
    in
    Html.div [] [ content ]


header order =
    PageHeader.view [ PageHeader.title order.name ]
