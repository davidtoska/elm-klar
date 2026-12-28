module HeaderInHelper exposing (view)

import Klar.PageHeader as PageHeader
import Klar.RemoteView as RemoteView


view model =
    RemoteView.view [] model.order (viewOrder model)


viewOrder : Model -> Order -> List (Html Msg)
viewOrder model order =
    [ PageHeader.view [ PageHeader.title order.name ] ]
