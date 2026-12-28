module Beside exposing (view)

import Html
import Klar.PageHeader as PageHeader
import Klar.RemoteView as RemoteView


view model =
    Html.div []
        [ RemoteView.view [] model.items (\items -> [ Html.h2 [] [ Html.text "Section" ] ])
        , PageHeader.view [ PageHeader.title "Items" ]
        , Html.h1 [] [ Html.text "Also beside" ]
        ]
