module Klar.Calendar.Types exposing (..)

{-| The types of the calendar: its state, messages, configuration, marks and the
context the view parts share. Unexposed.
-}

import Dict exposing (Dict)
import Klar.Date as Date exposing (Date)
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Size(..), Tone)


type State
    = State Inner


type alias Inner =
    { id : String
    , year : Int
    , month : Int
    , months : Int
    , focus : Date
    , positioned : Bool
    , panel : Panel
    , cursor : Int
    , selection : Selection
    , hover : Maybe Date
    , today : Maybe Date
    }


type Panel
    = DaysPanel
    | MonthsPanel Int
    | YearsPanel Int


type Selection
    = SingleSelection (Maybe Date)
    | RangeSelection RangeState


type RangeState
    = RangeNone
    | RangeChoosing Date
    | RangeDone Date Date


{-| The part of the configuration `update` needs. The view puts it in the
messages it sends, so `update` always works from the latest state (key presses
that arrive before the next render still add up) and never needs the
attributes.
-}
type alias Bounds =
    { today : Maybe Date
    , min : Date
    , max : Date
    , firstDay : Int
    }


type Msg
    = Noop
    | Move Bounds Step Bool
    | Pick Bounds Date
    | Hover (Maybe Date)
    | OpenMonths Bounds Int Int
    | OpenYears Bounds Int
    | PanelStep Int
    | PanelEdge Bool
    | PanelPage Int
    | PickYear Int
    | ChooseMonth Bounds Int Int
    | Back


{-| A move of the focused day. The `Bool` of `Move` says whether the browser
focus follows it (keyboard) or stays on the button that was clicked.
-}
type Step
    = ByDays Int
    | WeekStart
    | WeekEnd
    | ByMonths Int
    | Page Int
    | GoTo Date


type Attribute msg
    = Attribute (Config msg -> Config msg)


type alias Config msg =
    { today : Maybe Date
    , min : Maybe Date
    , max : Maybe Date
    , disabledWhen : Date -> Bool
    , weekNumbers : Bool
    , todayButton : Bool
    , marks : Remote (List Marker)
    , fromBackend : Bool
    , freshness : Freshness
    , onRetry : Maybe msg
    , settings : Settings
    , locale : Locale
    , size : Size
    , ariaLabel : Maybe String
    , maxRangeDays : Maybe Int
    , announce : Bool
    }


type Marker
    = Marker Date MarkKind String


type MarkKind
    = Dot Tone
    | Count Int


type alias Strings =
    { calendar : String
    , previousMonth : String
    , nextMonth : String
    , previousYear : String
    , nextYear : String
    , previousYears : String
    , nextYears : String
    , chooseMonth : String
    , chooseYear : String
    , week : String
    , weekNumber : String
    , today : String
    , loading : String
    , retry : String
    , selected : String -> String
    , started : String -> String
    , period : String -> String -> String
    }


type alias Ctx msg =
    { toMsg : Msg -> msg
    , config : Config msg
    , bounds : Bounds
    , s : Inner
    , text : Strings
    , marks : Dict Int (List Marker)
    , span : Maybe Span
    }


type alias Span =
    { from : Date
    , to : Date
    , preview : Bool
    }
