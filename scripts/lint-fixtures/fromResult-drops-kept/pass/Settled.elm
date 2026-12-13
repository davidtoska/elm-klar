module Settled exposing (update)

import Klar.Remote as Remote


update msg model =
    case msg of
        Reload ->
            { model | items = Remote.refresh model.items }

        GotItems result ->
            { model | items = Remote.settle model.items result }

        GotOnce result ->
            { model | once = Remote.fromResult result }
