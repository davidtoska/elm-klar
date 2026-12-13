module Outside exposing (view)

import Html
import Klar.PageHeader as PageHeader
import Klar.RemoteView as RemoteView


view model =
    PageHeader.view [ PageHeader.title "Items" ]
        :: RemoteView.view [] model.items (\items -> [ Html.h2 [] [ Html.text "Section" ], PageHeader.view [ PageHeader.title "Inner", PageHeader.headingLevel 2 ] ])
