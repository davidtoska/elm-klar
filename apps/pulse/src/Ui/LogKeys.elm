module Ui.LogKeys exposing (shortcuts)

{-| The keys of the log explorer (screen 7), kept out of `Page.Logs` for its size: `/` the query, `t` the range,
`p` pause, and on the open line `f`, `x` and `c`. Arrows and Enter on the rows are the table's own.
-}

import Copy.Logs as Copy
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut


{-| The three line keys act on the line open in the detail pane and do nothing while none is open.
-}
shortcuts : Settings -> { focus : String -> msg, pause : msg, filter : msg, exclude : msg, context : msg } -> List (Shortcut.Shortcut msg)
shortcuts settings config =
    let
        l =
            Settings.locale settings

        key letter label msg =
            Shortcut.shortcut (Shortcut.char letter) (Copy.keyGroup l) label msg
    in
    [ key '/' (Copy.keyQuery l) (config.focus "logs-search")
    , key 't' (Copy.keyRange l) (config.focus "range-preset")
    , key 'p' (Copy.keyPause l) config.pause
    , key 'f' (Copy.keyFilter l) config.filter
    , key 'x' (Copy.keyExclude l) config.exclude
    , key 'c' (Copy.showContext l) config.context
    ]
