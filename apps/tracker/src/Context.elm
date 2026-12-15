module Context exposing (Context, Out(..), make)

{-| What every page gets from Main: the settings Klar's components take (language, theme,
density, zone, clock), what the signed-in person may do, the project they work in, the
server's today, and the prefix of the page's Idempotency-Keys. Main builds one per call;
a page never keeps it.
-}

import Api exposing (Session)
import Klar.Settings exposing (Settings)
import Route exposing (Route)


type alias Context =
    { settings : Settings
    , can : String -> Bool
    , currentProject : Maybe String
    , today : String
    , keySeed : String
    }


{-| What a page asks Main to do: show a toast, go to an address, or leave the session.
-}
type Out
    = Notify String
    | Go Route
    | SessionEnded


make : Settings -> Maybe Session -> String -> Context
make settings session keySeed =
    { settings = settings
    , can = \permission -> Maybe.map (Api.can permission) session |> Maybe.withDefault False
    , currentProject = Nothing
    , today = Maybe.map .today session |> Maybe.withDefault ""
    , keySeed = keySeed
    }
