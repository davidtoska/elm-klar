module Unnamed exposing (view)

import Klar.Tabs as Tabs


view model =
    Tabs.view TabsMsg [ Tabs.tabs tabs ] model.tabs
