module HelperOutside exposing (view)

import Html
import Klar.PageHeader as PageHeader
import Klar.RemoteView as RemoteView


view model =
    Html.div []
        [ header model
        , RemoteView.view [] model.order (viewOrder { header = "header" })
        ]


header : Model -> Html Msg
header model =
    PageHeader.view [ PageHeader.title "Orders" ]


viewOrder options order =
    [ PageHeader.view [ PageHeader.title order.name, PageHeader.headingLevel 2 ] ]
