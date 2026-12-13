module Dropped exposing (update)

import Klar.Remote as Remote


update msg model =
    case msg of
        Reload ->
            { model | items = Remote.refresh model.items }

        GotItems result ->
            { model | items = Remote.fromResult result }
