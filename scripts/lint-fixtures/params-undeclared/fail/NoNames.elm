module NoNames exposing (init, update)

import Klar.ServerList as ServerList


init =
    (ServerList.init "orders" []).state


update status model =
    ServerList.setParams [ ( "status", status ) ] model.orders
