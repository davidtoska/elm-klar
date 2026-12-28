module Lists exposing (start)

import Klar.ServerList as ServerList


start kind =
    (ServerList.init kind.name []).state |> ServerList.setParamNames kind.params
