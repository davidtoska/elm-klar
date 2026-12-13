module Listened exposing (listener, subscriptions)

import Klar.Shortcut as Shortcut


subscriptions toMsg shortcuts state =
    Shortcut.subscription toMsg shortcuts state


listener toMsg shortcuts state =
    Shortcut.listen toMsg shortcuts state
