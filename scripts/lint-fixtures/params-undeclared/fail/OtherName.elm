module OtherName exposing (init, update)

import Klar.ServerList as ServerList


init =
    (ServerList.init "orders" []).state |> ServerList.setParamNames [ "status", "customer" ]


update status model =
    ServerList.setParams [ ( "status", status ), ( "overdue", "true" ) ] model.orders
