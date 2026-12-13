module Inside exposing (view)

import Html
import Klar.RemoteView as RemoteView


view model =
    RemoteView.view [] model.items (\items -> [ Html.h1 [] [ Html.text "Items" ] ])
