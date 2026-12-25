module Context exposing (Context, allowed, can, make, mayChange)

{-| What every page needs to write its texts and times: the settings Klar's components take
(language, theme, density, zone), the language alone for `Copy`, and the clock. Main builds one
per view; pages never keep it. It also carries what the person may do, so that a page never offers
an action the server refuses.
-}

import Api exposing (User)
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings
import Time


type alias Context =
    { settings : Settings.Settings
    , locale : Locale
    , now : Time.Posix
    , role : String
    , depotIds : List Int
    , permissions : List String
    }


make : Settings.Settings -> Time.Posix -> Maybe User -> Context
make settings now user =
    { settings = settings
    , locale = Settings.locale settings
    , now = now
    , role = Maybe.map .role user |> Maybe.withDefault ""
    , depotIds = Maybe.map .depotIds user |> Maybe.withDefault []
    , permissions = Maybe.map .permissions user |> Maybe.withDefault []
    }


can : String -> Context -> Bool
can permission ctx =
    List.member permission ctx.permissions


{-| The person's permissions for a record of this depot: only the reading ones when it is another
dispatcher's.
-}
allowed : Int -> List String -> Context -> List String
allowed depotId permissions ctx =
    if mayChange depotId ctx then
        permissions

    else
        List.filter (\p -> String.endsWith ".read" p || p == "export.csv") permissions


{-| Whether the person may change a record of this depot: a dispatcher with depots of their own
changes only those (the server's rule); everyone else is held back by the permissions alone.
-}
mayChange : Int -> Context -> Bool
mayChange depotId ctx =
    ctx.role /= "dispatcher" || List.isEmpty ctx.depotIds || List.member depotId ctx.depotIds
