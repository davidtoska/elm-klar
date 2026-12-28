module Grid exposing (init, open)

import Klar.Drawer as Drawer
import Klar.TimeGrid as TimeGrid


init =
    { drawer = Drawer.init "shift", grid = TimeGrid.init "schedule-grid" |> TimeGrid.showDate today }


open model =
    Drawer.open "schedule-grid" model.drawer
