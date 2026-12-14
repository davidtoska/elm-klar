module Palette exposing (open)

import Klar.CommandPalette as CommandPalette


open model =
    CommandPalette.open "" model.palette
