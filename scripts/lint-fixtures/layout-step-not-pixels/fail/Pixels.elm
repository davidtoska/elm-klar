module Pixels exposing (view)

import Klar.Layout as Layout


-- expect: Layout.gap 16 is not 16 px: the number counts steps of 4 px, and above 12 it is drawn as step 12 (48 px)
-- expect: write Layout.gap 4 (16 px)
-- expect: write Layout.padding 6 (24 px)
-- expect: write Layout.padding 6 (24 px) or Layout.padding 8 (32 px)
-- expect: write Layout.gap 12 (48 px)
-- expect: Layout.gap 12 (48 px) is the largest step


view children =
    Layout.stack [ Layout.gap 16, Layout.padding 24 ]
        [ Layout.row [ Layout.gap 64, Layout.padding 28 ] children
        , Layout.row [ Layout.gap 48 ] children
        ]
