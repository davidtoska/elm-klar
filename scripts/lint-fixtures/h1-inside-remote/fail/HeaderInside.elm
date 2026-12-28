module HeaderInside exposing (view)

import Klar.PageHeader as PageHeader
import Klar.RemoteView as RemoteView


view model =
    RemoteView.view [] model.items (\items -> [ PageHeader.view [ PageHeader.title "Items" ] ])
