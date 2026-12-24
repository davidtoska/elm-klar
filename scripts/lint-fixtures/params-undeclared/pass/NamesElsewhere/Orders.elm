module Orders exposing (update)

import Klar.ServerList as ServerList


update status model =
    ServerList.setParams [ ( "status", status ) ] model.orders
