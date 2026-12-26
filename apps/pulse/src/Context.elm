module Context exposing (Context, Out(..), Undo)

{-| What every page gets, and what a page may ask Main to do (COMMON 1.15).
-}

import Api
import Json.Encode as E
import Klar.Settings exposing (Settings)
import Klar.Theme as Theme
import Route exposing (Route)


type alias Context =
    { settings : Settings
    , user : Api.User
    , can : String -> Bool
    , keySeed : String
    , teams : List Api.Team
    , services : List Api.ServiceName
    , tags : List String
    }


{-| What takes back an action: the request the Undo button of its toast sends. It is data, so it works after the
person has gone to another page.
-}
type alias Undo =
    { key : String, path : String, body : E.Value }


{-| `NamesWanted` reads the services and tags to choose from again: something changed them, or a form is about to offer them.
`Go` asks first when the page holds unsaved work. `Visit` is an address with a query, for a page that holds none.
`PagesChanged` says that an incident was acknowledged or closed, so the banner and the bell ask again at once.
`AccountChanged` says that the person changed the own account: the session is read again before the next page.
-}
type Out
    = Notify Theme.Tone String
    | Replace String
    | Go Route
    | Visit String
    | SessionEnded
    | PrintPage
    | PagesChanged
    | AccountChanged
    | NamesWanted
    | Undoable String Undo
