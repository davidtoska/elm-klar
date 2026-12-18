module Hosted exposing (view)

import Html exposing (Html)
import Klar.AppShell as AppShell
import Klar.Modal as Modal


view toMsg state =
    AppShell.view [ AppShell.pageKey "home", AppShell.overlays [ Modal.view toMsg [] state "Edit" [] ] ] []
