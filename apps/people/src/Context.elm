module Context exposing (Context, Out(..), keys, lang)

{-| What every page is given by `Main`, and what a page can ask `Main` to do.
-}

import Api.Session exposing (Me, User)
import Browser.Navigation as Nav
import Klar.Api as KlarApi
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

    -- a window so narrow that a DataGrid lets its pinned columns scroll away
    , phone : Bool
    }


{-| What a page asks of `Main`: a message in the toast area, a new address, the end of
the session, a changed language, mode or density, a finished sign-in, or the query a list now shows (written to the address without a history entry).
`InboxChanged` brings the Inbox count for the navigation; `InboxStale` says it changed and must be asked again. `RefreshPages` names the entities the ticker saw change: the open page asks again if it shows one.
-}
type Out
    = Notify Theme.Tone String
    | Go Route
    | SessionEnded
    | SettingsChanged Settings
    | ChooseLocale String
    | SignedIn
    | ReplaceQuery String
    | InboxChanged Int
    | InboxStale
    | RefreshPages (List String)


{-| The `Idempotency-Key`s of one part of a page. The word is its own in the page: two parts with the
same one would count the same keys.
-}
keys : { a | keySeed : String } -> String -> KlarApi.Keys
keys ctx part =
    KlarApi.keys (ctx.keySeed ++ "-" ++ part)


lang : Context -> Locale
lang ctx =
    Settings.locale ctx.settings
