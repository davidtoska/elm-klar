module Pixels exposing (view)

import Klar.Layout as Layout


view children =
    Layout.stack [ Layout.gap 16, Layout.padding 24 ] children
