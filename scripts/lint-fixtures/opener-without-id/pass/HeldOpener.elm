module HeldOpener exposing (open)

import Klar.Drawer as Drawer


open model =
    Drawer.open model.openerId model.drawer
