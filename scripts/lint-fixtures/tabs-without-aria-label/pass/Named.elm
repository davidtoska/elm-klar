module Named exposing (view)

import Klar.Tabs as Tabs


view model =
    Tabs.view TabsMsg [ Tabs.tabs tabs, Tabs.ariaLabel "Order sections" ] model.tabs
