module Declared exposing (clear, init, update)

import Klar.ServerList as ServerList


init =
    (ServerList.init "orders" []).state |> ServerList.setParamNames [ "status", "customer" ]


update status model =
    ServerList.setParams [ ( "status", status ) ] model.orders


clear model =
    ServerList.setParams [] model.orders
