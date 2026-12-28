module Page.Left exposing (answered)

{-| The answer to a save whose form was left before it came. The form on the screen is another one, so it keeps what
is typed in it and the address stays; the person is told how the save went.

@docs answered

-}

import Api
import Context exposing (Out(..))
import Klar.Api as KlarApi
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote exposing (Problem)
import Klar.Theme as Theme


{-| `said` names what was saved.
-}
answered : Locale -> (a -> String) -> Result Problem a -> List Out
answered l said result =
    case result of
        Ok saved ->
            [ Notify Theme.Success (said saved), Reload ]

        Err failure ->
            if KlarApi.sessionEnded failure then
                [ SessionLost ]

            else
                [ Notify Theme.Danger (Locale.pick l { en = "What you left was not saved. ", nb = "Det du forlot, ble ikke lagret. " } ++ Api.message l failure) ]
