module Context exposing (Context, Out(..))

{-| What every page gets, and what a page may ask Main to do (COMMON 1.15).
-}

import Api
import Klar.Settings exposing (Settings)
import Klar.Theme as Theme
import Route exposing (Route)


type alias Context =
    { settings : Settings
    , user : Api.User
    , can : String -> Bool
    , keySeed : String
    , teams : List Api.Team
    }


type Out
    = Notify Theme.Tone String
    | Replace String
    | Go Route
    | SessionEnded
    | PrintPage
