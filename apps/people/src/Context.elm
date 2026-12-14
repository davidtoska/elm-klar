module Context exposing (Context, Out(..), lang)

{-| What every page is given by `Main`, and what a page can ask `Main` to do.
-}

import Api.Session exposing (Me, User)
import Browser.Navigation as Nav
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Route exposing (Route)


type alias Context =
    { key : Nav.Key
    , settings : Settings
    , me : Me
    , user : User
    , can : String -> Bool
    , keySeed : String
    }


{-| What a page asks of `Main`: a message in the toast area, a new address, the end of
the session, a changed language, mode or density, or a finished sign-in.
-}
type Out
    = Notify Theme.Tone String
    | Go Route
    | SessionEnded
    | SettingsChanged Settings
    | ChooseLocale String
    | SignedIn


lang : Context -> Locale
lang ctx =
    Settings.locale ctx.settings
