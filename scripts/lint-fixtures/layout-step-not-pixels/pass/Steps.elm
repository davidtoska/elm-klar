module Steps exposing (view)

import Klar.Layout as Layout


view model children =
    Layout.stack [ Layout.gap 4, Layout.padding 12, Layout.maxWidth 640 ]
        [ Layout.row [ Layout.gap model.gap ] children ]
