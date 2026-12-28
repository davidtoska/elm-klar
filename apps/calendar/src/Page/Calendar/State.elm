module Page.Calendar.State exposing (Model, Moving, clockMoved, entries, init, occurrences, openRoute, primaryId, replaceEntry, setChoices, showFocus, shownDate, shownRoute, signedOut)

{-| What the calendar page holds, and what is read from it or put into it without a request.
`Page.Calendar` has the messages.
-}

import Api.Occurrences as Served
import Api.People exposing (Hour)
import Context exposing (Out(..))
import Dict exposing (Dict)
import Gcal exposing (CalendarEntry, EventTime(..))
import Klar.Calendar as Calendar
import Klar.ContextMenu as ContextMenu
import Klar.Date as Date exposing (Date)
import Klar.Remote as Remote exposing (Problem, Remote(..))
import Klar.TimeGrid as TimeGrid
import Occurrence exposing (Occurrence)
import Page.Calendar.Choices as Choices exposing (Choices)
import Page.Calendar.Colleague as Colleague
import Page.Calendar.Move as Move
import Page.Calendar.Narrow as Narrow
import Page.Calendar.Range exposing (spanOf)
import Route exposing (Mode(..))
import Time


{-| A move or resize on the grid while it is saved: drawn as a `pending` draft in
place of the occurrence, and dropped (the event springs back) when the save fails.
-}
type alias Moving =
    { occurrence : Occurrence
    , when : TimeGrid.When
    }


type alias Model =
    { calendars : Remote (List CalendarEntry)
    , items : List Served.Occurrence
    , stale : List Served.Stale
    , truncated : Bool
    , days : Dict String Int
    , second : Maybe ( String, Time.Zone )
    , eventsProblem : Maybe Problem
    , ticket : Int
    , mode : Mode
    , focus : Date
    , grid : TimeGrid.State
    , moving : Maybe Moving
    , returnTo : Maybe String
    , mini : Calendar.State
    , routed : Bool
    , demoOpened : Bool
    , more : Int
    , context : ContextMenu.State String
    , move : Move.Model
    , choices : Choices.Model
    , weekStart : Int
    , hours : List Hour
    , opened : Bool
    , narrow : Narrow.Model
    , held : Maybe ( Date, Date )
    , colleague : Colleague.Model
    }


{-| The page for an address: a dated address opens that period.
-}
init : String -> Route.Route -> Model
init seed route =
    let
        epoch =
            Date.fromEpochDay 0

        ( mode, focus, routed ) =
            case route of
                Route.Dated m date ->
                    ( m, date, True )

                _ ->
                    ( WeekMode, epoch, False )
    in
    { calendars = Loading
    , items = []
    , stale = []
    , truncated = False
    , days = Dict.empty
    , second = Nothing
    , eventsProblem = Nothing
    , ticket = 0
    , mode = mode
    , focus = focus
    , grid = TimeGrid.init "calendar-grid" |> TimeGrid.setSpan (spanOf { weekends = True, weekStart = 1, columns = 7 } mode) |> TimeGrid.showDate focus
    , moving = Nothing
    , returnTo = Nothing
    , mini = Calendar.init "mini-calendar"
    , routed = routed
    , demoOpened = False
    , more = 0
    , context = ContextMenu.init "agenda-context"
    , move = Move.init (seed ++ "-calendar")
    , choices = Choices.init seed
    , weekStart = 1
    , hours = []
    , opened = False
    , narrow = Narrow.init
    , held = Nothing
    , colleague = Colleague.init
    }


{-| Nobody is signed in: the lists are forgotten, the period on screen stays.
-}
signedOut : String -> Model -> Model
signedOut seed model =
    { model | calendars = Loading, items = [], stale = [], days = Dict.empty, choices = Choices.init seed, move = Move.init (seed ++ "-calendar"), opened = False, held = Nothing, colleague = Colleague.init }


entries : Model -> List CalendarEntry
entries model =
    Remote.toMaybe model.calendars |> Maybe.withDefault []


{-| The occurrences on screen, in the wall minutes of the person's zone. Those the
person declined are not drawn unless the "View" menu asks for them.
-}
occurrences : Time.Zone -> Model -> List Occurrence
occurrences zone model =
    model.items
        |> List.filter (\item -> model.choices.value.declined || not (item.invited && item.response == "declined"))
        |> List.map (Occurrence.fromServed zone (entries model))


{-| The day the calendar stands on.
-}
shownDate : Model -> Date
shownDate model =
    model.focus


{-| The address of the period on screen.
-}
shownRoute : Model -> Route.Route
shownRoute model =
    Route.Dated model.mode model.focus


{-| A dated address opens that period.
-}
openRoute : Mode -> Date -> Model -> Model
openRoute mode date model =
    showFocus { model | mode = mode, focus = date, mini = model.mini |> Calendar.setValue (Just date) |> Calendar.showDate date }


{-| The zone changed: a calendar that showed today shows the new today.
-}
clockMoved : { before : Date, today : Date } -> Model -> Model
clockMoved dates model =
    showFocus
        { model
            | focus =
                if model.focus == dates.before then
                    dates.today

                else
                    model.focus
        }


{-| The choices of the "View" menu, as the session has them.
-}
setChoices : Choices -> Model -> Model
setChoices choices model =
    showFocus { model | choices = Choices.adopt choices model.choices }


{-| The grid shows the period of `focus` in the span of `mode`.
-}
showFocus : Model -> Model
showFocus model =
    { model | grid = model.grid |> TimeGrid.setSpan (spanOf { weekends = model.choices.value.weekends, weekStart = model.weekStart, columns = Narrow.columns model.narrow } model.mode) |> TimeGrid.showDate model.focus }


primaryId : Model -> String
primaryId model =
    entries model
        |> List.filter .primary
        |> List.head
        |> Maybe.map .id
        |> Maybe.withDefault "primary"


replaceEntry : CalendarEntry -> Model -> Model
replaceEntry entry model =
    { model | calendars = Remote.map (Gcal.replaceEntry entry) model.calendars }
