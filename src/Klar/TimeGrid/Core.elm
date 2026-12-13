module Klar.TimeGrid.Core exposing
    ( Cell
    , Column
    , Config
    , Context
    , Drag(..)
    , DragMsg(..)
    , Event(..)
    , EventAttribute(..)
    , Extra
    , Finished
    , Gesture(..)
    , Grab
    , GrabMsg(..)
    , LayoutMsg(..)
    , Model
    , Msg(..)
    , Note(..)
    , Place
    , Placement(..)
    , Point
    , Press
    , Selection
    , SlotMsg(..)
    , Spot
    , State(..)
    , Surface(..)
    , bodyId
    , cellId
    , dayLabel
    , defaultConfig
    , defaultExtra
    , eventDomId
    , eventKeys
    , eventTabStop
    , finish
    , focus
    , focusEvent
    , gridId
    , helpId
    , init
    , noteText
    , reveal
    , rootId
    , rowId
    , setSpan
    , showDate
    , slotKeys
    , slotTabStop
    , timeText
    , update
    , visibleRange
    )

{-| The state, the messages and the update of `Klar.TimeGrid`. Not exposed.

Every `Msg` variant and every `State` field the grid needs is defined here, so the
slices that fill in the behaviour (S3 slot keyboard and create, S4 event keyboard,
S5 pointer, S6 remote, S7 resources and overflow) each fill only their own part:

  - `updateSlots`, `slotKeys`, `slotTabStop` (S3)
  - `updateGrab`, `eventKeys`, `eventTabStop` (S4)
  - `updateDrag` (S5)
  - `updateLayout` (S7; the toggles are already complete)
  - `noteText` (S3, S4 and S6 each their own notes)

Invariants:

  - The state holds keys and numbers, never functions or records of the application
    (AGENTS.md); `Time.Zone` and `Time.Posix` are plain data.
  - Times in a `Place` are wall minutes (`Klar.TimeGrid.Wall.minute`); minutes in a
    `Cell` are minutes of the day. A moment is made only when a gesture finishes
    (`Placement`), by the view that knows the zone, so `update` never needs the
    settings.
  - A finished gesture is `finish`ed: `serial` goes up by one and `finished` holds it,
    so `TimeGrid.change before after` reads it exactly once (the `Kanban.move` rule).

-}

import Browser.Dom as Dom
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Tone)
import Klar.TimeGrid.Layout as Layout
import Klar.TimeGrid.Span as Span exposing (Span)
import Klar.TimeGrid.Wall as Wall
import Task
import Time



-- STATE


{-| The grid's state: what the user is doing right now, nothing of the application.
-}
type State
    = State Model


{-| The fields of the state.

  - `id`: the DOM id of the root (`init`).
  - `shown`, `span`: the date the grid shows and how many days around it.
  - `surface`: which of the two tab stops was used last (for `focus`).
  - `cell`: the slot cell that holds the Tab stop of the slot grid.
  - `event`: the key of the event that holds the Tab stop of the events.
  - `selection`: a new-event selection in progress (S3).
  - `grab`: a keyboard move or resize in progress (S4).
  - `drag`, `dragTimer`: the pointer gesture and the counter of its long-press timer (S5).
  - `allDayOpen`: the all-day row shows all its lanes ("+n more" pressed, S7).
  - `overflow`: the cell whose "+n" list of hidden events is open (S7).
  - `serial`, `finished`: the last finished gesture (see `finish`).
  - `note`: what the live region says about the last step.

-}
type alias Model =
    { id : String
    , shown : Date
    , span : Span
    , surface : Surface
    , cell : Maybe Cell
    , event : Maybe String
    , selection : Maybe Selection
    , grab : Maybe Grab
    , drag : Drag
    , dragTimer : Int
    , allDayOpen : Bool
    , overflow : Maybe Cell
    , serial : Int
    , finished : Maybe Finished
    , note : Note
    }


{-| A grid that shows the work week of 3 January 2000 until `showDate`.
-}
init : String -> State
init domId =
    State
        { id = domId
        , shown = Date.fromEpochDay 10959
        , span = Span.workWeek
        , surface = Slots
        , cell = Nothing
        , event = Nothing
        , selection = Nothing
        , grab = Nothing
        , drag = Idle
        , dragTimer = 0
        , allDayOpen = False
        , overflow = Nothing
        , serial = 0
        , finished = Nothing
        , note = Quiet
        }


{-| The two tab stops.
-}
type Surface
    = Events
    | Slots


{-| A slot cell: the date and resource of its column and the minute of the day it
starts at (`resource` is the key of the resource, `Nothing` without resources).
-}
type alias Cell =
    { date : Date, resource : Maybe String, minute : Int }


{-| A new-event selection: the cell it started at and the cell it ends at (inclusive,
in the same column).
-}
type alias Selection =
    { anchor : Cell, end : Cell }


{-| Where an event is or would be: its resource and its start and end as wall minutes.
-}
type alias Place =
    { resource : Maybe String, start : Int, end : Int }


{-| A keyboard grab: the event, its title (for the announcements), where it was and
where it would go.
-}
type alias Grab =
    { key : String, title : String, from : Place, to : Place }


{-| The pointer gesture: nothing, pressed (under the 4 px threshold or waiting for the
long press), or dragging with the pointer at `x`, `y`.
-}
type Drag
    = Idle
    | Pressed Press
    | Dragging { press : Press, at : Point }


{-| A pointer position in CSS pixels (`clientX`, `clientY`).
-}
type alias Point =
    { x : Float, y : Float }


{-| What a press knows, decoded in the view: what it does, the pointer type (`"mouse"`,
`"touch"`, `"pen"`), where it was, the cell under it, the size of a column and of a
slot in pixels, the event's place (move and resize), and what turns a position back
into a moment (the columns, the slot length and the zone).
-}
type alias Press =
    { gesture : Gesture
    , pointer : String
    , at : Point
    , cell : Cell
    , columnWidth : Float
    , slotHeight : Float
    , place : Maybe Place
    , columns : List Column
    , slot : Int
    , zone : Time.Zone
    }


{-| What a press does: create in empty slots, move an event, resize an event's end.
-}
type Gesture
    = Creating
    | Moving String
    | Resizing String


{-| What the live region says about the last step. The text is made in `noteText`.
-}
type Note
    = Quiet
    | NotePeriod
    | NoteSelecting
    | NoteCreated
    | NoteSelectionCancelled
    | NoteGrabbed
    | NoteMoved
    | NoteDropped
    | NoteGrabCancelled
    | NoteUnavailable


{-| A finished gesture: the event's key (`Nothing` for a new event), its new time
and its resource key.
-}
type alias Finished =
    { event : Maybe String, when : Placement, resource : Maybe String }


{-| A time as the application reads it: moments for a timed event, dates (inclusive)
for an all-day event.
-}
type Placement
    = TimedAt { start : Time.Posix, end : Time.Posix }
    | AllDayOn { from : Date, to : Date }


{-| Records a finished gesture, to be read once by `TimeGrid.change`.
-}
finish : Finished -> Model -> Model
finish done model =
    { model | serial = model.serial + 1, finished = Just done }



-- MESSAGES


{-| The messages, one group per area.
-}
type Msg
    = NoOp
    | SlotMsg SlotMsg
    | GrabMsg GrabMsg
    | DragMsg DragMsg
    | LayoutMsg LayoutMsg


{-| The slot grid (S3). Targets are computed in the view (`slotKeys`).

  - `SlotFocus`: a cell got the focus (it holds the Tab stop now).
  - `SlotGo`: an arrow, Home/End or Ctrl+Home/End: focus this cell.
  - `SlotPeriod`: PageUp (-1) or PageDown (+1): the period before or after.
  - `SlotToday`: `t`: show and focus today.
  - `SlotSelect`: Enter or Space: start a new-event selection at the cell.
  - `SlotExtend`: Shift+Up/Down: the selection now ends at the cell.
  - `SlotCreate`: Enter during a selection: a new event at this time.
  - `SlotCancel`: Escape: drop the selection.

-}
type SlotMsg
    = SlotFocus Cell
    | SlotGo Cell
    | SlotPeriod Int
    | SlotToday Date
    | SlotSelect Cell
    | SlotExtend Cell
    | SlotCreate Placement
    | SlotCancel


{-| The events (S4). Targets are computed in the view (`eventKeys`).

  - `EventFocus`: an event got the focus (it holds the Tab stop now).
  - `EventGo`: an arrow or Home/End: focus this event.
  - `GrabStart`: Space: pick the event up.
  - `GrabTo`: an arrow or Shift+arrow while grabbed: it would go here.
  - `GrabDrop`: Enter or Space while grabbed: move it to this time.
  - `GrabCancel`: Escape: put it back and keep the focus on it.
  - `GrabLeave`: Tab or the focus left: put it back.

-}
type GrabMsg
    = EventFocus String
    | EventGo String
    | GrabStart { key : String, title : String, place : Place }
    | GrabTo Place
    | GrabDrop Placement
    | GrabCancel
    | GrabLeave


{-| The pointer (S5): a press, the long-press timer of a counter, a move and a
release over the window layer, and a cancel (Escape, or a release outside the window).
-}
type DragMsg
    = DragPress Press
    | DragLongPress Int
    | DragMove Point
    | DragRelease Point
    | DragCancel


{-| The parts of the view that open and close (S7).
-}
type LayoutMsg
    = ToggleAllDay
    | OpenOverflow Cell
    | CloseOverflow


{-| Handles a message.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State model) =
    let
        ( next, cmd ) =
            case msg of
                NoOp ->
                    ( model, Cmd.none )

                SlotMsg m ->
                    updateSlots m model

                GrabMsg m ->
                    updateGrab m model

                DragMsg m ->
                    updateDrag m model

                LayoutMsg m ->
                    updateLayout m model
    in
    ( State next, cmd )


{-| S3 fills the branches marked "S3".
-}
updateSlots : SlotMsg -> Model -> ( Model, Cmd Msg )
updateSlots msg model =
    case msg of
        SlotFocus cell ->
            ( { model | cell = Just cell, surface = Slots }, Cmd.none )

        SlotGo _ ->
            -- S3
            ( model, Cmd.none )

        SlotPeriod _ ->
            -- S3
            ( model, Cmd.none )

        SlotToday _ ->
            -- S3
            ( model, Cmd.none )

        SlotSelect _ ->
            -- S3
            ( model, Cmd.none )

        SlotExtend _ ->
            -- S3
            ( model, Cmd.none )

        SlotCreate _ ->
            -- S3
            ( model, Cmd.none )

        SlotCancel ->
            -- S3
            ( model, Cmd.none )


{-| S4 fills the branches marked "S4".
-}
updateGrab : GrabMsg -> Model -> ( Model, Cmd Msg )
updateGrab msg model =
    case msg of
        EventFocus key ->
            ( { model | event = Just key, surface = Events }, Cmd.none )

        EventGo _ ->
            -- S4
            ( model, Cmd.none )

        GrabStart _ ->
            -- S4
            ( model, Cmd.none )

        GrabTo _ ->
            -- S4
            ( model, Cmd.none )

        GrabDrop _ ->
            -- S4
            ( model, Cmd.none )

        GrabCancel ->
            -- S4
            ( model, Cmd.none )

        GrabLeave ->
            -- S4
            ( model, Cmd.none )


{-| S5 fills the branches marked "S5".
-}
updateDrag : DragMsg -> Model -> ( Model, Cmd Msg )
updateDrag msg model =
    case msg of
        DragPress _ ->
            -- S5
            ( model, Cmd.none )

        DragLongPress _ ->
            -- S5
            ( model, Cmd.none )

        DragMove _ ->
            -- S5
            ( model, Cmd.none )

        DragRelease _ ->
            -- S5
            ( model, Cmd.none )

        DragCancel ->
            -- S5
            ( { model | drag = Idle }, Cmd.none )


updateLayout : LayoutMsg -> Model -> ( Model, Cmd Msg )
updateLayout msg model =
    case msg of
        ToggleAllDay ->
            ( { model | allDayOpen = not model.allDayOpen }, Cmd.none )

        OpenOverflow cell ->
            ( { model | overflow = Just cell }, Cmd.none )

        CloseOverflow ->
            ( { model | overflow = Nothing }, Cmd.none )



-- EVENTS


{-| An event of the application: its id (made into a key in the view with the grid's
`Ids`), its title, its time and the rest.
-}
type Event id
    = Event { id : id, title : String, when : Placement, extra : Extra }


{-| What the event attributes set. `resource` is the key of the resource.
-}
type alias Extra =
    { resource : Maybe String
    , detail : Maybe String
    , tone : Maybe Tone
    , category : Maybe Int
    , tentative : Bool
    , muted : Bool
    , pending : Bool
    , locked : Bool
    }


{-| No resource, no detail, the default look.
-}
defaultExtra : Extra
defaultExtra =
    { resource = Nothing
    , detail = Nothing
    , tone = Nothing
    , category = Nothing
    , tentative = False
    , muted = False
    , pending = False
    , locked = False
    }


{-| A setting of one event.
-}
type EventAttribute
    = EventAttribute (Extra -> Extra)



-- CONFIG


{-| What the attributes of the grid set. `resources` are keys and labels; `hours` and
`slotMinutes` as given (the view checks them).
-}
type alias Config id msg =
    { eventIds : Maybe (Ids id)
    , events : Maybe { range : { from : Date, to : Date }, remote : Remote (List (Event id)) }
    , resources : List { key : String, label : String }
    , hours : { from : Int, to : Int }
    , slotMinutes : Int
    , maxHeight : Maybe Int
    , onOpen : Maybe (id -> msg)
    , onRetry : Maybe msg
    , readOnly : Bool
    , ariaLabel : String
    , settings : Settings
    }


{-| 00:00 to 24:00 in slots of 30 minutes, no events, English, UTC.
-}
defaultConfig : Config id msg
defaultConfig =
    { eventIds = Nothing
    , events = Nothing
    , resources = []
    , hours = { from = 0, to = 24 }
    , slotMinutes = 30
    , maxHeight = Nothing
    , onOpen = Nothing
    , onRetry = Nothing
    , readOnly = False
    , ariaLabel = ""
    , settings = Settings.default
    }



-- KEYBOARD CONTEXT


{-| A column of the grid: a date, and a resource key when there are resources
(day-major: every resource of the first day, then of the next).
-}
type alias Column =
    { date : Date, resource : Maybe String }


{-| An event as the keyboard sees it: its key, title, the column of its first piece
(`column` is -1 for an all-day bar, with `lane`), the minutes of the day of that piece
as drawn, its place (wall minutes) and whether it may be moved.
-}
type alias Spot =
    { key : String
    , title : String
    , column : Int
    , lane : Int
    , top : Int
    , bottom : Int
    , place : Place
    , allDay : Bool
    , movable : Bool
    }


{-| What the view knows that the keys need: the columns, the slot length, the shown
hours (minutes of the day), the zone, today, whether the grid is read only, the
focusable events in keyboard order, and which cells do not exist (minutes of the day
per column index).
-}
type alias Context =
    { columns : List Column
    , slot : Int
    , hours : Layout.Hours
    , zone : Time.Zone
    , today : Maybe Date
    , readOnly : Bool
    , spots : List Spot
    , skipped : Int -> Int -> Bool
    }


{-| The keys of the slot cell that holds the Tab stop (S3).
-}
slotKeys : Context -> Model -> Cell -> List ( String, Msg )
slotKeys _ _ _ =
    -- S3
    []


{-| The keys of the event that holds the Tab stop (S4). The view adds Enter for
`onOpen` after these, so a binding of Enter here (a drop) wins.
-}
eventKeys : Context -> Model -> Spot -> List ( String, Msg )
eventKeys _ _ _ =
    -- S4
    []


{-| The cell that holds the Tab stop of the slot grid: the last focused cell when it
is shown and exists, else the first cell of the first column that exists.
-}
slotTabStop : Context -> Model -> Maybe Cell
slotTabStop context model =
    let
        rows =
            List.range 0 ((context.hours.to - context.hours.from) // max 1 context.slot - 1)
                |> List.map (\r -> context.hours.from + r * context.slot)

        exists c minute =
            not (context.skipped c minute)

        shownAt cell =
            context.columns
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, col ) -> col.date == cell.date && col.resource == cell.resource)
                |> List.head
                |> Maybe.map Tuple.first

        current =
            model.cell
                |> Maybe.andThen
                    (\cell ->
                        case shownAt cell of
                            Just c ->
                                if List.member cell.minute rows && exists c cell.minute then
                                    Just cell

                                else
                                    Nothing

                            Nothing ->
                                Nothing
                    )

        first =
            case context.columns of
                col :: _ ->
                    rows
                        |> List.filter (exists 0)
                        |> List.head
                        |> Maybe.map (\minute -> { date = col.date, resource = col.resource, minute = minute })

                [] ->
                    Nothing
    in
    case current of
        Just cell ->
            Just cell

        Nothing ->
            first


{-| The event that holds the Tab stop of the events: the last focused one when it is
shown, else the first in keyboard order.
-}
eventTabStop : Context -> Model -> Maybe String
eventTabStop context model =
    let
        keys =
            List.map .key context.spots
    in
    case model.event of
        Just key ->
            if List.member key keys then
                Just key

            else
                List.head keys

        Nothing ->
            List.head keys


{-| What the live region says about the last step, or `""`. Each slice writes the
texts of its own notes.
-}
noteText : Locale -> Settings -> Model -> String
noteText locale _ model =
    case model.note of
        Quiet ->
            ""

        NotePeriod ->
            -- S3
            ""

        NoteSelecting ->
            -- S3
            ""

        NoteCreated ->
            -- S3
            ""

        NoteSelectionCancelled ->
            Locale.pick locale { en = "New event cancelled.", nb = "Ny hendelse avbrutt." }

        NoteGrabbed ->
            -- S4
            ""

        NoteMoved ->
            -- S4
            ""

        NoteDropped ->
            -- S4
            ""

        NoteGrabCancelled ->
            Locale.pick locale { en = "Move cancelled.", nb = "Flytting avbrutt." }

        NoteUnavailable ->
            Locale.pick locale { en = "That time does not exist on this day.", nb = "Det tidspunktet finnes ikke denne dagen." }



-- SHOWN DAYS


{-| Shows the period around a date. Leaves a selection or a grab.
-}
showDate : Date -> State -> State
showDate date (State model) =
    State { model | shown = date, selection = Nothing, grab = Nothing, drag = Idle, overflow = Nothing }


{-| Shows another span around the same date.
-}
setSpan : Span -> State -> State
setSpan span (State model) =
    State { model | span = span, selection = Nothing, grab = Nothing, drag = Idle, overflow = Nothing }


{-| The first and last date shown.
-}
visibleRange : State -> { from : Date, to : Date }
visibleRange (State model) =
    Span.range model.span model.shown



-- FOCUS


{-| Focuses the tab stop used last (the root when it is not drawn).
-}
focus : State -> Cmd Msg
focus (State model) =
    case ( model.surface, model.event, model.cell ) of
        ( Events, Just key, _ ) ->
            Internal.focusFirst [ eventDomId model.id key, model.id ] NoOp

        ( _, _, Just cell ) ->
            Internal.focusFirst [ cellId model.id cell, model.id ] NoOp

        _ ->
            Internal.focus model.id NoOp


{-| Scrolls the body so the hour that holds a minute of the day is at its top.
Nothing happens when that hour is not shown.
-}
reveal : Int -> State -> Cmd Msg
reveal minuteOfTheDay (State model) =
    let
        target =
            rowId model.id (clamp 0 1380 ((minuteOfTheDay // 60) * 60))

        body =
            bodyId model.id
    in
    Task.map3 (\viewport row box -> viewport.viewport.y + row.element.y - box.element.y)
        (Dom.getViewportOf body)
        (Dom.getElement target)
        (Dom.getElement body)
        |> Task.andThen (\y -> Dom.setViewportOf body 0 y)
        |> Task.attempt (\_ -> NoOp)


{-| Focuses an event by its key.
-}
focusEvent : String -> State -> Cmd Msg
focusEvent key (State model) =
    Internal.focusFirst [ eventDomId model.id key, model.id ] NoOp



-- IDS


{-| The root, the same element in every state of the data.
-}
rootId : String -> String
rootId id =
    id


{-| The help line every surface is described by.
-}
helpId : String -> String
helpId id =
    id ++ "-help"


{-| The scrolling body.
-}
bodyId : String -> String
bodyId id =
    id ++ "-body"


{-| The slot grid.
-}
gridId : String -> String
gridId id =
    id ++ "-grid"


{-| The row of a minute of the day.
-}
rowId : String -> Int -> String
rowId id minute =
    id ++ "-time-" ++ String.fromInt minute


{-| A slot cell.
-}
cellId : String -> Cell -> String
cellId id cell =
    id
        ++ "-cell-"
        ++ String.fromInt (Date.toEpochDay cell.date)
        ++ "-"
        ++ Internal.percentEncode (Maybe.withDefault "" cell.resource)
        ++ "-"
        ++ String.fromInt cell.minute


{-| An event's button.
-}
eventDomId : String -> String -> String
eventDomId id key =
    id ++ "-event-" ++ Internal.percentEncode key



-- TEXT


{-| "Tuesday 15 December" / "tirsdag 15. desember".
-}
dayLabel : Locale -> Date -> String
dayLabel locale date =
    let
        weekday =
            Locale.weekdayLong locale (Date.weekday date)

        dayNumber =
            Format.int locale (Date.day date)

        month =
            Locale.monthLong locale (Date.month date)
    in
    Locale.pick locale
        { en = weekday ++ " " ++ dayNumber ++ " " ++ month
        , nb = weekday ++ " " ++ dayNumber ++ ". " ++ month
        }


{-| A moment on the 24-hour clock of the settings (`10:30`, with "UTC" while the zone
is not known), with the offset when the wall time happens twice that night
(`02:30 UTC+2`).
-}
timeText : Settings -> Time.Posix -> String
timeText settings posix =
    let
        zone =
            Settings.zone settings
    in
    if Wall.repeats zone (Wall.minute zone posix) then
        Format.time zone posix ++ " " ++ Wall.offsetText (Wall.offset zone posix)

    else
        Settings.time settings posix
