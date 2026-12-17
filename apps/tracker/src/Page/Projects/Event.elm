module Page.Projects.Event exposing (Event(..))

{-| What a projects page tells Main: a project was created (open it), go to another address
of the projects, show a toast, or the session ended.
-}

import Api exposing (ProjectDetail)
import Json.Encode as E
import Route exposing (ProjectsTarget)


type Event
    = Saved ProjectDetail
    | GoTo ProjectsTarget
    | Told String
    | Expired
    | ExpiredWith E.Value
