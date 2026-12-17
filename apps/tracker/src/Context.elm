module Context exposing (Context, Out(..), make)

{-| What every page gets from Main: the settings Klar's components take (language, theme,
density, zone, clock), what the signed-in person may do, the project they work in, the
server's today, and the prefix of the page's Idempotency-Keys. Main builds one per call;
a page never keeps it.
-}

import Api exposing (Session)
import Json.Encode as E
import Klar.Settings exposing (Settings)
import Route exposing (Route)


type alias Context =
    { settings : Settings
    , can : String -> Bool
    , currentProject : Maybe String
    , today : String
    , keySeed : String
    , me : Int
    , leadOf : List Int
    , query : String
    , listKeys : List String
    , listReturn : String
    }


{-| What a page asks Main to do: show a toast, go to an address, write the query of the list into the address, keep a form's draft across a sign-in, or leave the session.
-}
type Out
    = Notify String
    | Go Route
    | SessionEnded
    | ReplaceQuery String
    | ReplaceAddress String
    | PushAddress String
    | KeepDraft E.Value
    | RefreshViews


make : Settings -> Maybe Session -> String -> String -> Context
make settings session keySeed query =
    { settings = settings
    , can = \permission -> Maybe.map (Api.can permission) session |> Maybe.withDefault False
    , currentProject = Maybe.andThen .currentProject session
    , today = Maybe.map .today session |> Maybe.withDefault ""
    , keySeed = keySeed
    , me = Maybe.map (.user >> .id) session |> Maybe.withDefault 0
    , leadOf = Maybe.map .leadOf session |> Maybe.withDefault []
    , query = query
    , listKeys = []
    , listReturn = ""
    }
