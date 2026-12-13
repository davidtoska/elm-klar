module Silenced exposing (subscriptions)

import Klar.Shortcut as Shortcut


subscriptions toMsg shortcuts state =
    -- klar-lint: verified the keys are listened for in the page script
    Shortcut.subscription toMsg shortcuts state
