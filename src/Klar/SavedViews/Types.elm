module Klar.SavedViews.Types exposing (..)

{-| The internal types of `Klar.SavedViews` that do not mention `SavedView`. Not exposed.
-}

import Klar.Internal.Freshness exposing (Freshness)
import Klar.Remote as Remote
import Klar.Rule exposing (Rule)
import Klar.Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme exposing (Size)


type Mode
    = Browsing
    | Saving Form
    | Renaming String Form
    | Deleting String


type alias Form =
    { name : String
    , note : String
    , problem : Maybe Problem
    }


type Problem
    = Missing
    | Taken


type alias Config msg =
    { current : Maybe Rule
    , currentQuery : Maybe Table.Query
    , currentLayout : Maybe Table.Layout
    , currentParams : Maybe (List ( String, String ))
    , settings : Settings
    , label : Maybe String
    , alignEnd : Bool
    , size : Size
    , source : Source
    , onRetry : Maybe msg
    , shareable : Bool
    }


{-| How the request for the views stands, from `remote`.
-}
type Source
    = Waiting
    | FailedWith Remote.Problem
    | Ready Freshness


type alias Texts =
    { views : String
    , title : String
    , activeView : String
    , noViews : String
    , defaultBadge : String
    , sharedBadge : String
    , modified : String
    , defaultView : String
    , rename : String
    , delete : String
    , deleteQuestion : String -> String
    , saveCurrent : String
    , updateView : String -> String
    , reset : String
    , noFilters : String
    , name : String
    , newName : String
    , namePlaceholder : String
    , note : String
    , optional : String
    , save : String
    , cancel : String
    , missing : String
    , taken : String
    , loading : String
    , retry : String
    , locked : String
    }
