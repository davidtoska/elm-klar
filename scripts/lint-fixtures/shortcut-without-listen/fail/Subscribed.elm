module Subscribed exposing (subscriptions)

import Klar.Shortcut as Shortcut


subscriptions toMsg shortcuts state =
    Shortcut.subscription toMsg shortcuts state
