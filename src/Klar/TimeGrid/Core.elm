module Klar.TimeGrid.Core exposing
    ( Away
    , Cell
    , Column
    , Config
    , Context
    , Drag(..)
    , DragMsg(..)
    , Event(..)
    , EventAttribute(..)
    , Extra
    , Finished
    , Grab
    , GrabMsg(..)
    , LayoutMsg(..)
    , Model
    , MonthMsg(..)
    , Msg(..)
    , Note(..)
    , Place
    , Placement(..)
    , Point
    , Press
    , Reveal
    , RevealMsg(..)
    , Sample
    , Selection
    , SlotMsg(..)
    , Spot
    , State(..)
    , Surface(..)
    , allDayRowId
    , allDayToggleId
    , barMarkId
    , bodyId
    , cellId
    , cellIdOf
    , columnIdPart
    , cornerId
    , dayId
    , dayLabel
    , dayTabStop
    , defaultConfig
    , defaultExtra
    , edgeOf
    , edgeText
    , eventDomId
    , eventKeys
    , eventTabStop
    , finish
    , focus
    , focusEvent
    , grabTarget
    , gridId
    , headId
    , helpId
    , holdsAtEdge
    , init
    , liveText
    , menuId
    , monthLabel
    , moreKey
    , moreListId
    , noteText
    , reveal
    , rootId
    , rowId
    , setSpan
    , showDate
    , showNext
    , showPrevious
    , slotKeys
    , slotTabStop
    , timeText
    , update
    , visibleRange
    , whenText
    , withdraw
    )

{-| The state, the messages and the update of `Klar.TimeGrid`. Not exposed.

Every `Msg` variant and every `State` field the grid needs is defined here, so the
slices that fill in the behaviour (S3 slot keyboard and create, S4 event keyboard,
S5 pointer, S6 remote, S7 resources and overflow) each fill only their own part:

  - `updateSlots`, `slotKeys`, `slotTabStop` (S3; the pure moves in `Klar.TimeGrid.Slots`)
  - `updateGrab`, `eventKeys`, `eventTabStop` (S4; the pure moves in `Klar.TimeGrid.Grab`)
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
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Color exposing (Color)
import Klar.ContextMenu as ContextMenu
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Tone)
import Klar.TimeGrid.Drag as Drag
import Klar.TimeGrid.Grab as Grab
import Klar.TimeGrid.Layout as Layout
import Klar.TimeGrid.Slots as Slots
import Klar.TimeGrid.Span as Span exposing (Span)
import Klar.TimeGrid.Wall as Wall
import Process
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
  - `drag`, `dragTimer`: the pointer gesture and the counter of its timers (the long
    press, and a mouse move held past the edge) (S5); `edgeHold`: a timer of a move
    held past the edge is running; `dragHome`: the date shown at the press (shown again
    when a drag held into another period is cancelled).
  - `allDayOpen`: the all-day row shows all its lanes ("+n more" pressed, S7).
  - `overflow`: the cell whose "+n" list of hidden events is open (S7); in a month,
    the day whose list is open (minute 0), opened from its "+n more" button (surface
    `Events`) or from the day itself (surface `Slots`), where the focus goes back.
  - `day`: the day of a month that holds the Tab stop of the days.
  - `serial`, `finished`: the last finished gesture (see `finish`).
  - `note`: what the live region says about the last step.
  - `menu`: the actions menu of an event (`TimeGrid.menu`), a `Klar.ContextMenu`
    whose target is the event's key; opened under the event, focus goes back to it.
    `menuOpening`: the key of a menu asked for whose `openFor` has not answered yet.
  - `revealed`: when the newest `reveal` heard from was asked for (0: none), so an older
    one that still waits for the grid gives up (`updateReveal`).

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
    , edgeHold : Bool
    , dragHome : Date
    , allDayOpen : Bool
    , overflow : Maybe Cell
    , day : Maybe Date
    , serial : Int
    , finished : Maybe Finished
    , note : Note
    , menu : ContextMenu.State String
    , menuOpening : Maybe String
    , revealed : Int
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
        , edgeHold = False
        , dragHome = Date.fromEpochDay 10959
        , allDayOpen = False
        , overflow = Nothing
        , day = Nothing
        , serial = 0
        , finished = Nothing
        , note = Quiet
        , menu = ContextMenu.init (menuId domId)
        , menuOpening = Nothing
        , revealed = 0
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
in the same column), and the slot length it was made with (for its spoken times).
-}
type alias Selection =
    { anchor : Cell, end : Cell, slot : Int }


{-| Where an event is or would be: its resource and its start and end as wall minutes.
-}
type alias Place =
    { resource : Maybe String, start : Int, end : Int }


{-| A keyboard grab: the event, its title (for the announcements), where it was and
where it would go, its true length in milliseconds (kept by a move across a change of
the clock) and whether it is an event over whole days (`allDay`).

`away` is set once Left or Right has carried it out of the period it was picked up
in (`GrabCarry`); `settling` is true from such a step until the event has the focus
again (its `EventFocus`, or the grid's `Dom.focus` done), so the blur of the element
the step took away does not put it back.

-}
type alias Grab =
    { key : String
    , title : String
    , from : Place
    , to : Place
    , length : Int
    , allDay : Bool
    , away : Maybe Away
    , settling : Bool
    }


{-| A grab carried to another period: the date the grid showed when it was picked up
(`home`, shown again on Escape), the place it came into the shown period at (`at`:
the view lays its copy out there and draws it where it would go, as it does a held
event in its own column) and the look of the event (`extra`), so the grid can draw it
while the application's events of the new period have no such event or are loading.
-}
type alias Away =
    { home : Date, at : Place, extra : Extra }


{-| The pointer gesture: nothing, pressed (under the 4 px threshold or waiting for the
long press), or dragging with the pointer at `at` and where it would land (`target`,
`Nothing` when the pressed column is gone). See `Klar.TimeGrid.Drag`.
-}
type Drag
    = Idle
    | Pressed Press
    | Dragging { press : Press, at : Sample, target : Maybe Drag.Target }


{-| A position in CSS pixels.
-}
type alias Point =
    Drag.Point


{-| A pointer event: the pointer in the window, the body's scroll, the buttons down.
-}
type alias Sample =
    Drag.Sample


{-| What a press knows, decoded in the view (`Klar.TimeGrid.Drag.Press`).
-}
type alias Press =
    Drag.Press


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
    | NoteEdge Bool
    | NoteEdgePeriod Bool
    | NoteCarried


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
    | MonthMsg MonthMsg
    | MenuOpen String
    | MenuMsg (ContextMenu.Msg String)
    | RevealMsg RevealMsg


{-| A `reveal` on its way: the minute of the hour's row, when it was asked for
(milliseconds, which tells a newer one from an older), how many times it has been tried
and where the body was scrolled to at the last try (0 while there is no body).
-}
type alias Reveal =
    { row : Int, asked : Int, tries : Int, top : Float }


{-| `RevealAsked`: a reveal has begun. `RevealFound`: where the body goes for the reveal
asked for at this time. `RevealDone`: the reveal asked for at this time has scrolled, or given way to the
person's own scroll. `RevealWaiting`: the hour is not on the page yet. `RevealAgain`:
the pause after that is over.
-}
type RevealMsg
    = RevealAsked Reveal
    | RevealFound Int { x : Float, y : Float }
    | RevealDone Int
    | RevealWaiting Reveal
    | RevealAgain Reveal


{-| The days of a month (`Klar.TimeGrid.MonthView`). Targets are computed in the view.

  - `DayFocus`: a day got the focus (it holds the Tab stop now).
  - `DayGo`: an arrow or Home/End: focus this day, showing its month when it is
    outside the shown weeks.
  - `DayPeriod`: PageUp, PageDown or `t`: show this date's month and focus it.
  - `DayOpen`: Enter or Space on a day with events: open the list of its events.

-}
type MonthMsg
    = DayFocus Date
    | DayGo Date
    | DayPeriod Date
    | DayOpen Date


{-| The slot grid (S3). Targets are computed in the view (`slotKeys`).

  - `SlotFocus`: a cell got the focus (it holds the Tab stop now).
  - `SlotGo`: an arrow, Home/End or Ctrl+Home/End: focus this cell.
  - `SlotPeriod`: PageUp or PageDown: show this date (the period before or after) and
    focus this cell (the same place, moved out of a stretch that does not exist).
  - `SlotToday`: `t`: show today and focus this cell.
  - `SlotSelect`: Enter or Space: start a new-event selection at the cell.
  - `SlotExtend`: Shift+Up/Down: the selection now ends at the cell.
  - `SlotCreate`: Enter during a selection: a new event at this time.
  - `SlotCancel`: Escape: drop the selection.

-}
type SlotMsg
    = SlotFocus Cell
    | SlotGo Cell
    | SlotPeriod Date Cell
    | SlotToday Date Cell
    | SlotSelect Selection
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
  - `GrabCarry`: Left or Right past the first or last column shown: show the period
    `shown` (the one after or before) with the event held at `place` in it, its first
    or last column. `extra` is the event's look, for the copy the grid draws there.
  - `GrabSettled`: the grid's focus of the event after a `GrabCarry` is done (`True`)
    or failed (`False`: the carry is put back, as Escape does). The event's own
    `EventFocus` settles it too.

-}
type GrabMsg
    = EventFocus String
    | EventGo String
    | GrabStart { key : String, title : String, place : Place, length : Int, allDay : Bool }
    | GrabTo Place
    | GrabCarry { shown : Date, place : Place, extra : Extra }
    | GrabSettled Bool
    | GrabDrop Placement
    | GrabCancel
    | GrabLeave


{-| The pointer (S5): a press, the long-press timer of a counter, the timer of a mouse
move held past the edge (`DragEdgeHold`, `Drag.edgeHoldMs`), a move and a release
over the body (and the window layer during a mouse drag), the body scrolled under a
drag, and a cancel (Escape, `pointercancel`).
-}
type DragMsg
    = DragPress Press
    | DragLongPress Int
    | DragEdgeHold Int
    | DragMove Sample
    | DragRelease Sample
    | DragScroll Point
    | DragCancel


{-| The parts of the view that open and close (S7).
-}
type LayoutMsg
    = ToggleAllDay
    | OpenOverflow Cell
    | CloseOverflow
    | LeaveOverflow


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

                MonthMsg m ->
                    updateMonth m model

                MenuOpen key ->
                    -- the context menu key, Shift+F10 or a right click on an event:
                    -- its menu opens under it, and focus goes back to it on close.
                    -- Never while an event is held: its keys are the grab's
                    -- nor during a pointer drag. The keys also send a `contextmenu` event
                    -- in some browsers: a second open of the same menu, on its way or
                    -- open already, is dropped
                    if model.grab /= Nothing || model.drag /= Idle || model.menuOpening == Just key || ContextMenu.target model.menu == Just key then
                        ( model, Cmd.none )

                    else
                        let
                            ( menu, menuCmd ) =
                                ContextMenu.openFor (eventDomId model.id key) key model.menu
                        in
                        ( { model | menu = menu, menuOpening = Just key, event = Just key, surface = Events }, Cmd.map MenuMsg menuCmd )

                MenuMsg m ->
                    let
                        ( menu, menuCmd ) =
                            ContextMenu.update m model.menu
                    in
                    ( { model | menu = menu, menuOpening = Nothing }, Cmd.map MenuMsg menuCmd )

                RevealMsg m ->
                    updateReveal m model
    in
    ( State next, cmd )


{-| The days of a month: focus, moves (a move out of the shown weeks shows the month
of the day it lands on), months, and opening a day's list of events.
-}
updateMonth : MonthMsg -> Model -> ( Model, Cmd Msg )
updateMonth msg model =
    case msg of
        DayFocus date ->
            ( { model | day = Just date, surface = Slots }, Cmd.none )

        DayGo date ->
            let
                range =
                    Span.range model.span model.shown

                outside =
                    Date.compare date range.from == LT || Date.compare date range.to == GT
            in
            ( { model
                | day = Just date
                , surface = Slots
                , shown =
                    if outside then
                        date

                    else
                        model.shown
                , note =
                    if outside then
                        NotePeriod

                    else
                        Quiet
              }
            , Internal.focusFirst [ dayId model.id date, model.id ] NoOp
            )

        DayPeriod date ->
            ( { model
                | day = Just date
                , surface = Slots
                , shown = date
                , overflow = Nothing
                , note =
                    if Span.range model.span date /= Span.range model.span model.shown then
                        NotePeriod

                    else
                        Quiet
              }
            , Internal.focusFirst [ dayId model.id date, model.id ] NoOp
            )

        DayOpen date ->
            ( { model | overflow = Just { date = date, resource = Nothing, minute = 0 }, day = Just date, surface = Slots }
            , Internal.focus (moreListId model.id) NoOp
            )


{-| The slot grid: focus, moves (a move past the first or last column shows the
period before or after), pages, today, and the new-event selection. The targets come
from `slotKeys`, so a cell here always exists.
-}
updateSlots : SlotMsg -> Model -> ( Model, Cmd Msg )
updateSlots msg model =
    case msg of
        SlotFocus cell ->
            ( { model
                | cell = Just cell
                , surface = Slots
                , selection =
                    -- a click in another column leaves a selection
                    model.selection
                        |> Maybe.andThen
                            (\s ->
                                if sameColumn s.anchor cell then
                                    Just s

                                else
                                    Nothing
                            )
              }
            , Cmd.none
            )

        SlotGo cell ->
            let
                range =
                    Span.range model.span model.shown

                outside =
                    Date.compare cell.date range.from == LT || Date.compare cell.date range.to == GT
            in
            ( { model
                | cell = Just cell
                , surface = Slots
                , shown =
                    if outside then
                        cell.date

                    else
                        model.shown
                , note =
                    if outside then
                        NotePeriod

                    else
                        Quiet
              }
            , focusCell model.id cell
            )

        SlotPeriod shown cell ->
            ( { model | shown = shown, cell = Just cell, surface = Slots, selection = Nothing, note = NotePeriod }
            , focusCell model.id cell
            )

        SlotToday today cell ->
            let
                moved =
                    Span.range model.span today /= Span.range model.span model.shown
            in
            ( { model
                | shown = today
                , cell = Just cell
                , surface = Slots
                , selection = Nothing
                , note =
                    if moved then
                        NotePeriod

                    else
                        Quiet
              }
            , focusCell model.id cell
            )

        SlotSelect selection ->
            ( { model | selection = Just selection, cell = Just selection.end, surface = Slots, grab = Nothing, note = NoteSelecting }
            , if selection.end == selection.anchor then
                Cmd.none

              else
                focusCell model.id selection.end
            )

        SlotExtend cell ->
            case model.selection of
                Just s ->
                    if sameColumn s.anchor cell then
                        ( { model | selection = Just { s | end = cell }, cell = Just cell, note = NoteSelecting }
                        , focusCell model.id cell
                        )

                    else
                        ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        SlotCreate placement ->
            case model.selection of
                Just s ->
                    ( finish { event = Nothing, when = placement, resource = s.anchor.resource }
                        { model | selection = Nothing, note = NoteCreated }
                    , Cmd.none
                    )

                Nothing ->
                    ( model, Cmd.none )

        SlotCancel ->
            case model.selection of
                Just _ ->
                    -- also a pointer drag that is creating it
                    ( { model | selection = Nothing, drag = Idle, note = NoteSelectionCancelled }, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )


sameColumn : Cell -> Cell -> Bool
sameColumn a b =
    a.date == b.date && a.resource == b.resource


focusCell : String -> Cell -> Cmd Msg
focusCell id cell =
    focusClear id [ cellId id cell, id ]


{-| Focuses the first of the ids that exists (as `Internal.focusFirst`), then scrolls
the body so the first id's element is clear of the sticky header and hours. The
browser scrolls a focused element only into the scrollport, where the sticky parts
can still cover it (a slot that comes back from the right stops under the hours).
-}
focusClear : String -> List String -> Cmd Msg
focusClear id ids =
    case Internal.focusChain ids of
        [] ->
            Cmd.none

        first :: rest ->
            List.foldl (\next task -> Task.onError (\_ -> Dom.focus next) task) (Dom.focus first) rest
                |> Task.andThen (\_ -> scrollClear id first)
                |> Task.attempt (\_ -> NoOp)


{-| Scrolls the body by what an element is past the visible part of it: beside the
sticky hours (the corner of the header is as wide; on the left, or on the right in a
right-to-left page, read from where the corner is in the body) and under the sticky
header and the all-day row that stays below it, to the scrollport's far edges (an all-day bar
is in that row: it only moves sideways). An element larger than the visible part shows
its start. Less than a pixel is not a move. Fails, and so does nothing, when an
element is not there (a month has no corner).
-}
scrollClear : String -> String -> Task.Task Dom.Error ()
scrollClear id target =
    Task.map2 Tuple.pair (Dom.getElement (bodyId id)) (Dom.getElement (cornerId id))
        |> Task.andThen
            (\( outer, corner ) ->
                Task.map5
                    (\head body element pinned isBar ->
                        let
                            along start size first last =
                                if start < first then
                                    start - first

                                else if start + size > last then
                                    min (start + size - last) (start - first)

                                else
                                    0

                            rightToLeft =
                                corner.element.x + corner.element.width / 2 > outer.element.x + outer.element.width / 2

                            ( inlineFirst, inlineLast ) =
                                if rightToLeft then
                                    ( corner.element.x + corner.element.width - body.viewport.width, corner.element.x )

                                else
                                    ( corner.element.x + corner.element.width, corner.element.x + body.viewport.width )

                            dx =
                                along element.element.x element.element.width inlineFirst inlineLast

                            dy =
                                if isBar && pinned > 0 then
                                    0

                                else
                                    along element.element.y
                                        element.element.height
                                        (head.element.y + head.element.height + pinned)
                                        (head.element.y + body.viewport.height)
                        in
                        { x = body.viewport.x + dx, y = body.viewport.y + dy, moved = abs dx >= 1 || abs dy >= 1 }
                    )
                    (Dom.getElement (headId id))
                    (Dom.getViewportOf (bodyId id))
                    (Dom.getElement target)
                    (pinnedHeight id)
                    (Dom.getElement (barMarkId target) |> Task.map (\_ -> True) |> Task.onError (\_ -> Task.succeed False))
            )
        |> Task.andThen
            (\to ->
                if to.moved then
                    Dom.setViewportOf (bodyId id) to.x to.y

                else
                    Task.succeed ()
            )


{-| The height of the all-day row when it stays under the header while the hours scroll;
0 when it scrolls with them (all its lanes are shown, which could fill the grid: then it
is drawn without the id).
-}
pinnedHeight : String -> Task.Task x Float
pinnedHeight id =
    Dom.getElement (allDayRowId id)
        |> Task.map (\row -> row.element.height)
        |> Task.onError (\_ -> Task.succeed 0)


{-| Takes back what the live region said about the last gesture (see `TimeGrid.withdraw`).
-}
withdraw : State -> State
withdraw (State model) =
    State
        { model
            | note =
                case model.note of
                    NoteDropped ->
                        NoteGrabCancelled

                    NoteCreated ->
                        NoteSelectionCancelled

                    _ ->
                        model.note
        }


{-| The events: focus, moves between events, and the keyboard grab. The targets come
from `eventKeys`, which only offers a grab for an event that may be moved. A drop
where the event already is finishes nothing; a real drop focuses the event again
after the application has drawn it at its new time.
-}
updateGrab : GrabMsg -> Model -> ( Model, Cmd Msg )
updateGrab msg model =
    case msg of
        EventFocus key ->
            ( { model
                | event = Just key
                , surface = Events
                , grab =
                    -- the held event has the focus again after a carry: from now on a
                    -- blur is the person leaving
                    Maybe.map
                        (\g ->
                            if g.key == key then
                                { g | settling = False }

                            else
                                g
                        )
                        model.grab
              }
            , Cmd.none
            )

        EventGo key ->
            ( { model | event = Just key, surface = Events, note = Quiet }
            , focusClear model.id [ eventDomId model.id key ]
            )

        GrabStart g ->
            ( { model
                | grab =
                    Just
                        { key = g.key
                        , title = g.title
                        , from = g.place
                        , to = g.place
                        , length = g.length
                        , allDay = g.allDay
                        , away = Nothing
                        , settling = False
                        }
                , event = Just g.key
                , surface = Events
                , selection = Nothing
                , note = NoteGrabbed
              }
            , Cmd.none
            )

        GrabTo place ->
            case model.grab of
                Just g ->
                    if Span.isMonth model.span then
                        -- a bar held in a month that goes to another week is a new
                        -- element (the weeks are groups of their own): focus it again,
                        -- and the blur of the old one is not the person leaving
                        ( { model | grab = Just { g | to = place, settling = True }, note = NoteMoved }
                        , Dom.focus (eventDomId model.id g.key)
                            |> Task.attempt (\result -> GrabMsg (GrabSettled (result == Ok ())))
                        )

                    else
                        -- the held event is drawn where it would go: keep it in view, as
                        -- a week of resources scrolls sideways
                        ( { model | grab = Just { g | to = place }, note = NoteMoved }
                        , Task.attempt (\_ -> NoOp) (scrollClear model.id (eventDomId model.id g.key))
                        )

                Nothing ->
                    ( model, Cmd.none )

        GrabCarry c ->
            -- past the first or last column: the grid shows the period after or
            -- before (the application sees `visibleRange` change and fetches it) and
            -- keeps holding the event, drawn from the grab while that period's events
            -- have no such event; its element may be a new one, so focus it again
            case model.grab of
                Just g ->
                    let
                        away =
                            case g.away of
                                Just a ->
                                    { a | at = c.place }

                                Nothing ->
                                    { home = model.shown, at = c.place, extra = c.extra }
                    in
                    ( { model
                        | shown = c.shown
                        , grab = Just { g | to = c.place, away = Just away, settling = True }
                        , event = Just g.key
                        , surface = Events
                        , selection = Nothing
                        , overflow = Nothing
                        , note = NoteCarried
                      }
                    , Cmd.batch
                        [ Dom.focus (eventDomId model.id g.key)
                            |> Task.attempt (\result -> GrabMsg (GrabSettled (result == Ok ())))
                        , Task.attempt (\_ -> NoOp) (scrollClear model.id (eventDomId model.id g.key))
                        ]
                    )

                Nothing ->
                    ( model, Cmd.none )

        GrabSettled focused ->
            -- the event is always drawn while held (`View`), so the focus lands; if it
            -- did not, nothing could drop or cancel the grab: put it back, at home
            case model.grab of
                Just g ->
                    if focused then
                        ( { model | grab = Just { g | settling = False } }, Cmd.none )

                    else
                        updateGrab GrabCancel model

                Nothing ->
                    ( model, Cmd.none )

        GrabDrop placement ->
            case model.grab of
                Just g ->
                    if g.to == g.from then
                        ( { model | grab = Nothing, note = NoteGrabCancelled }, Cmd.none )

                    else
                        ( finish { event = Just g.key, when = placement, resource = g.to.resource }
                            { model | grab = Nothing, event = Just g.key, surface = Events, note = NoteDropped }
                        , focusClear model.id [ eventDomId model.id g.key, model.id ]
                        )

                Nothing ->
                    ( model, Cmd.none )

        GrabCancel ->
            -- Escape puts it back: a grab carried to another period goes home with
            -- the grid, and the focus follows it once it is drawn there again
            case model.grab of
                Just g ->
                    case g.away of
                        Just a ->
                            ( { model | grab = Nothing, shown = a.home, selection = Nothing, overflow = Nothing, note = NoteGrabCancelled }
                            , focusClear model.id [ eventDomId model.id g.key, model.id ]
                            )

                        Nothing ->
                            if Span.isMonth model.span then
                                -- a bar held in a month and moved to another week is a
                                -- new element there; put back in its own week it is a new
                                -- element again, so the focus follows it
                                ( Tuple.first (leaveGrab model)
                                , focusClear model.id [ eventDomId model.id g.key, model.id ]
                                )

                            else
                                leaveGrab model

                Nothing ->
                    ( model, Cmd.none )

        GrabLeave ->
            -- the blur of the element a carry took away is not the person leaving
            case model.grab of
                Just g ->
                    if g.settling then
                        ( model, Cmd.none )

                    else
                        leaveGrab model

                Nothing ->
                    ( model, Cmd.none )


{-| Puts a held event back where it was. A grab carried to another period leaves the
grid on that period: the focus has gone elsewhere, and the period is not moved under it.
-}
leaveGrab : Model -> ( Model, Cmd Msg )
leaveGrab model =
    case model.grab of
        Just _ ->
            ( { model | grab = Nothing, note = NoteGrabCancelled }, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


{-| The pointer, with the rules of `Klar.TimeGrid.Drag`. A press takes the place of
a keyboard grab. While a drag creates, its selection is the state's `selection`, so
the cells draw it as the keyboard's does. A drop that lands where the event already
is, or a release before the drag started, finishes nothing, except a mouse click on a
slot, which creates an event of one slot there (a touch or pen tap does not); a real drop finishes a
`Change` (focusing a moved event again, as the keyboard does) and is announced.

A press during a keyboard grab carried to another period puts the event back without
going home: the press was aimed at the period shown, which stays.

-}
updateDrag : DragMsg -> Model -> ( Model, Cmd Msg )
updateDrag msg model =
    case msg of
        DragPress press ->
            let
                timer =
                    model.dragTimer + 1
            in
            ( { model
                | drag = Pressed press
                , dragTimer = timer
                , edgeHold = False
                , dragHome = model.shown
                , grab = Nothing
                , note =
                    -- the note of a grab the press takes the place of
                    if isEdgeNote model.note then
                        Quiet

                    else
                        model.note
              }
            , if Drag.waitsForLongPress press then
                Process.sleep Drag.longPressMs |> Task.perform (\_ -> DragMsg (DragLongPress timer))

              else
                Cmd.none
            )

        DragLongPress timer ->
            case model.drag of
                Pressed press ->
                    if timer == model.dragTimer && Drag.waitsForLongPress press then
                        ( lift press press.at model, Cmd.none )

                    else
                        ( model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        DragMove sample ->
            case model.drag of
                Pressed press ->
                    if press.pointer == "mouse" && sample.buttons == 0 then
                        -- the button was let go where the grid could not see it
                        ( { model | drag = Idle }, Cmd.none )

                    else if Drag.passed press sample then
                        if Drag.waitsForLongPress press then
                            -- a finger that moves before the long press scrolls
                            ( { model | drag = Idle }, Cmd.none )

                        else
                            liftHolding True press sample model

                    else
                        ( model, Cmd.none )

                Dragging d ->
                    if d.press.pointer == "mouse" && sample.buttons == 0 then
                        ( cancelDrag model, cancelFocus model )

                    else
                        liftHolding True d.press sample model

                Idle ->
                    ( model, Cmd.none )

        DragScroll scroll ->
            case model.drag of
                Dragging d ->
                    let
                        at =
                            d.at
                    in
                    -- a scroll is not the person's input (a flip can scroll the body): it
                    -- stops a hold that is no longer past the edge, never starts one
                    liftHolding False d.press { at | scroll = scroll } model

                _ ->
                    ( model, Cmd.none )

        DragRelease sample ->
            case model.drag of
                Dragging d ->
                    dropDrag d.press (Drag.target d.press sample) { model | drag = Idle }

                Pressed press ->
                    case ( press.pointer, press.gesture ) of
                        ( "mouse", Drag.Creating ) ->
                            -- a mouse click on a slot (under the threshold) creates an
                            -- event of one slot there, as Enter and Enter; a tap does not
                            dropDrag press (Drag.target press press.at) { model | drag = Idle }

                        _ ->
                            ( { model | drag = Idle }, Cmd.none )

                Idle ->
                    ( model, Cmd.none )

        DragEdgeHold timer ->
            -- a mouse move held past the edge: show the period after or before, with
            -- the event under the pointer in it, and say so. The next step waits for
            -- the mouse to move again (past the edge): a window that lost the mouse
            -- (Alt+Tab, a dialog) sends no move, and must not page on by itself
            case model.drag of
                Dragging d ->
                    if timer == model.dragTimer && model.edgeHold then
                        case Drag.beyond d.press d.at of
                            Just later ->
                                let
                                    shown =
                                        if later then
                                            Span.next model.span model.shown

                                        else
                                            Span.previous model.span model.shown

                                    press =
                                        d.press
                                in
                                let
                                    lifted =
                                        lift { press | period = press.period + daysBetween model.span model.shown shown }
                                            d.at
                                            { model | shown = shown, edgeHold = False, overflow = Nothing }
                                in
                                -- the element with the focus (the pressed event, mostly) may
                                -- not be in the period now shown; the body keeps it, so
                                -- Escape (handled on the body) still ends the drag
                                ( { lifted | note = NoteEdgePeriod later }
                                , Dom.focus (bodyId model.id) |> Task.attempt (\_ -> NoOp)
                                )

                            Nothing ->
                                ( { model | edgeHold = False }, Cmd.none )

                    else
                        ( model, Cmd.none )

                _ ->
                    if timer == model.dragTimer then
                        ( { model | edgeHold = False }, Cmd.none )

                    else
                        ( model, Cmd.none )

        DragCancel ->
            ( cancelDrag model, cancelFocus model )


{-| `lift`, and the timer of a mouse move held past the edge: started by a move
(`arm`) past it (`Drag.holdsAtEdge`), stopped when it comes back.
-}
liftHolding : Bool -> Press -> Sample -> Model -> ( Model, Cmd Msg )
liftHolding arm press sample model =
    let
        lifted =
            lift press sample model
    in
    case Drag.beyond press sample of
        Just _ ->
            if arm && Drag.holdsAtEdge press && not model.edgeHold then
                let
                    timer =
                        model.dragTimer + 1
                in
                ( { lifted | dragTimer = timer, edgeHold = True }
                , Process.sleep Drag.edgeHoldMs |> Task.perform (\_ -> DragMsg (DragEdgeHold timer))
                )

            else
                ( lifted, Cmd.none )

        Nothing ->
            if model.edgeHold then
                ( { lifted | dragTimer = model.dragTimer + 1, edgeHold = False }, Cmd.none )

            else
                ( lifted, Cmd.none )


{-| The days from the first shown date of one period to that of another.
-}
daysBetween : Span -> Date -> Date -> Int
daysBetween span from to =
    Date.toEpochDay (Span.range span to).from - Date.toEpochDay (Span.range span from).from


{-| The drag with the pointer at a sample: where it would land, and for create the
selection the cells draw.
-}
lift : Press -> Sample -> Model -> Model
lift press sample model =
    let
        target =
            Drag.target press sample
    in
    { model
        | drag = Dragging { press = press, at = sample, target = target }
        , selection =
            case target of
                Just (Drag.Selecting selection) ->
                    Just selection

                _ ->
                    model.selection
        , note =
            -- a move held at the first or last column while the pointer is past it;
            -- the note stays while the event stays on that column, so a pointer that
            -- wobbles over the edge does not make it be said again
            -- (and after a flip, the note that says the new period stays the same way)
            case ( Drag.beyond press sample, edgeOf model.note ) of
                ( Just later, Just l ) ->
                    if l == later then
                        model.note

                    else
                        NoteEdge later

                ( Just later, Nothing ) ->
                    NoteEdge later

                ( Nothing, Just later ) ->
                    if Drag.columnAt press (Drag.offset press sample).x == edgeColumn later press then
                        model.note

                    else
                        Quiet

                ( Nothing, Nothing ) ->
                    Quiet
    }


edgeColumn : Bool -> Press -> Int
edgeColumn later press =
    if later then
        List.length press.columns - 1

    else
        0


isEdgeNote : Note -> Bool
isEdgeNote note =
    edgeOf note /= Nothing


{-| The edge a note of a pointer held past it is about (`True`: the last day shown).
-}
edgeOf : Note -> Maybe Bool
edgeOf note =
    case note of
        NoteEdge later ->
            Just later

        NoteEdgePeriod later ->
            Just later

        _ ->
            Nothing


dropDrag : Press -> Maybe Drag.Target -> Model -> ( Model, Cmd Msg )
dropDrag press target model =
    case ( press.gesture, target ) of
        ( Drag.Creating, Just (Drag.Selecting selection) ) ->
            ( finish { event = Nothing, when = TimedAt (Drag.when press (Drag.Selecting selection)), resource = selection.anchor.resource }
                { model | selection = Nothing, cell = Just selection.end, surface = Slots, note = NoteCreated }
            , Cmd.none
            )

        ( Drag.Moving key, Just (Drag.Placing place) ) ->
            dropPlace press key place model

        ( Drag.Resizing key, Just (Drag.Placing place) ) ->
            dropPlace press key place model

        ( Drag.Creating, _ ) ->
            ( { model | selection = Nothing }, Cmd.none )

        _ ->
            ( model, Cmd.none )


dropPlace : Press -> String -> Place -> Model -> ( Model, Cmd Msg )
dropPlace press key place model =
    if Just place == press.place then
        -- nothing moved: a note of the edge would outlive the drag, so say it ended
        ( { model
            | note =
                if isEdgeNote model.note then
                    NoteGrabCancelled

                else
                    model.note
          }
        , Cmd.none
        )

    else
        ( finish { event = Just key, when = TimedAt (Drag.when press (Drag.Placing place)), resource = place.resource }
            { model | event = Just key, surface = Events, note = NoteDropped }
        , focusClear model.id [ eventDomId model.id key, model.id ]
        )


{-| Ends a pointer gesture without a change: a drag that was creating takes its
selection with it, and a drag that had started says it was cancelled (and a move
held into another period shows the period it began in again).
-}
cancelDrag : Model -> Model
cancelDrag model =
    case model.drag of
        Dragging d ->
            case d.press.gesture of
                Drag.Creating ->
                    { model | drag = Idle, selection = Nothing, note = NoteSelectionCancelled }

                _ ->
                    -- a move held into another period goes back to the period it began in
                    { model
                        | drag = Idle
                        , shown =
                            if d.press.period == 0 then
                                model.shown

                            else
                                model.dragHome
                        , note = NoteGrabCancelled
                    }

        _ ->
            { model | drag = Idle }


{-| The focus after `cancelDrag` (given the model before it): a move or resize held
into another period took the focus to the body (`DragEdgeHold`); back in the period
it began in, the event has it again.
-}
cancelFocus : Model -> Cmd Msg
cancelFocus model =
    case model.drag of
        Dragging d ->
            if d.press.period == 0 then
                Cmd.none

            else
                case d.press.gesture of
                    Drag.Moving key ->
                        focusClear model.id [ eventDomId model.id key, bodyId model.id ]

                    Drag.Resizing key ->
                        focusClear model.id [ eventDomId model.id key, bodyId model.id ]

                    Drag.Creating ->
                        Cmd.none

        _ ->
            Cmd.none


updateLayout : LayoutMsg -> Model -> ( Model, Cmd Msg )
updateLayout msg model =
    case msg of
        ToggleAllDay ->
            ( { model | allDayOpen = not model.allDayOpen }, Cmd.none )

        OpenOverflow cell ->
            -- the list is focused on open; its "+n" button takes the Tab stop of the
            -- events, so focus comes back to it
            ( { model | overflow = Just cell, event = Just (moreKey cell), surface = Events }
            , Internal.focus (moreListId model.id) NoOp
            )

        CloseOverflow ->
            -- Escape or a click away: focus goes back to the "+n" button, or to the
            -- day of a month whose list was opened from the day itself
            case model.overflow of
                Just cell ->
                    ( { model | overflow = Nothing }
                    , case model.surface of
                        Slots ->
                            Internal.focusFirst [ dayId model.id cell.date, model.id ] NoOp

                        Events ->
                            Internal.focusFirst [ eventDomId model.id (moreKey cell), model.id ] NoOp
                    )

                Nothing ->
                    ( model, Cmd.none )

        LeaveOverflow ->
            -- Tab, or a pick that opened the event: the focus goes on where the browser
            -- or the application takes it
            ( { model | overflow = Nothing }, Cmd.none )



-- EVENTS


{-| An event of the application: its id (made into a key in the view with the grid's
`Ids`), its title, its time and the rest.
-}
type Event id
    = Event { id : id, title : String, when : Placement, extra : Extra }


{-| What the event attributes set. `resource` is the key of the resource.
`background` makes it a shaded range behind the events, never an event the keyboard
or the pointer takes (the view sets such events apart before anything else).
-}
type alias Extra =
    { resource : Maybe String
    , detail : Maybe String
    , tone : Maybe Tone
    , category : Maybe Int
    , color : Maybe Color
    , tentative : Bool
    , cancelled : Bool
    , declined : Bool
    , pending : Bool
    , locked : Bool
    , keepInSight : Bool
    , background : Bool
    }


{-| No resource, no detail, the default look.
-}
defaultExtra : Extra
defaultExtra =
    { resource = Nothing
    , detail = Nothing
    , tone = Nothing
    , category = Nothing
    , color = Nothing
    , tentative = False
    , cancelled = False
    , declined = False
    , pending = False
    , locked = False
    , keepInSight = False
    , background = False
    }


{-| A setting of one event.
-}
type EventAttribute
    = EventAttribute (Extra -> Extra)



-- CONFIG


{-| What the attributes of the grid set. `resources` are keys and labels; `hours`,
`workingHours` and `slotMinutes` as given (the view checks them);
`resourceWorkingHours` by resource key, each replacing `workingHours` for its resource.
-}
type alias Config id msg =
    { events : Maybe { ids : Ids id, range : { from : Date, to : Date }, remote : Remote (List (Event id)) }
    , resources : List { key : String, label : String }
    , hours : { from : Int, to : Int }
    , workingHours : List { days : List Time.Weekday, from : Int, to : Int }
    , resourceWorkingHours : List { key : String, workingHours : List { days : List Time.Weekday, from : Int, to : Int } }
    , slotMinutes : Int
    , maxHeight : Maybe Int
    , onOpen : Maybe (id -> msg)
    , onOpenDay : Maybe (Date -> msg)
    , onRetry : Maybe msg
    , menu : Maybe (id -> List (Menu.Item msg))
    , readOnly : Bool
    , creatable : Bool
    , ariaLabel : String
    , settings : Settings
    }


{-| 00:00 to 24:00 in slots of 30 minutes, no events, English, UTC.
-}
defaultConfig : Config id msg
defaultConfig =
    { events = Nothing
    , resources = []
    , hours = { from = 0, to = 24 }
    , workingHours = []
    , resourceWorkingHours = []
    , slotMinutes = 30
    , maxHeight = Nothing
    , onOpen = Nothing
    , onOpenDay = Nothing
    , onRetry = Nothing
    , menu = Nothing
    , readOnly = False
    , creatable = True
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
as drawn, its place (wall minutes), its time as the application gave it (`when`, for
the true length a move keeps), whether it may be moved and its look (`extra`, which a
grab carried to another period draws with).
-}
type alias Spot =
    { key : String
    , title : String
    , column : Int
    , lane : Int
    , top : Int
    , bottom : Int
    , place : Place
    , when : Placement
    , allDay : Bool
    , movable : Bool
    , extra : Extra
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
    , creatable : Bool
    , spots : List Spot
    , skipped : Int -> Int -> Bool
    }


{-| The keys of the slot cell that holds the Tab stop. An arrow with nowhere to go is
taken all the same (`NoOp`), so it does not scroll the body under the focus.

  - Arrows: the cell above, below, left, right (Left and Right go on into the period
    before or after); Home and End: the first and last cell of the column; Ctrl+Home
    and Ctrl+End (Cmd on a Mac): the first and last cell of the grid; PageUp and
    PageDown: the period before and after; `t`: today.
  - Enter or Space starts a new-event selection of one slot, Shift+Up or Shift+Down
    one of two (unless read only). During a selection the arrows Up and Down (with or
    without Shift) move its end, Enter or Space creates, Escape cancels.

-}
slotKeys : Context -> Model -> Cell -> List ( String, Msg )
slotKeys context model cell =
    let
        go target =
            case target of
                Just c ->
                    SlotMsg (SlotGo c)

                Nothing ->
                    NoOp

        extend target =
            case target of
                Just c ->
                    SlotMsg (SlotExtend c)

                Nothing ->
                    NoOp

        startWith target =
            case target of
                Just c ->
                    SlotMsg (SlotSelect { anchor = cell, end = c, slot = context.slot })

                Nothing ->
                    NoOp

        period shown =
            let
                moved =
                    Slots.shiftedCell model.span model.shown shown cell
            in
            case Slots.at context { date = moved.date, resource = moved.resource } moved.minute of
                Just c ->
                    SlotMsg (SlotPeriod shown c)

                Nothing ->
                    NoOp

        today =
            case context.today of
                Just date ->
                    let
                        moved =
                            Slots.todayCell model.span date cell
                    in
                    case Slots.at context { date = moved.date, resource = moved.resource } moved.minute of
                        Just c ->
                            [ ( "t", SlotMsg (SlotToday date c) ) ]

                        Nothing ->
                            []

                Nothing ->
                    []

        navigation =
            [ ( "ArrowUp", go (Slots.up context cell) )
            , ( "ArrowDown", go (Slots.down context cell) )
            , ( "ArrowLeft", go (Slots.left context model.span model.shown cell) )
            , ( "ArrowRight", go (Slots.right context model.span model.shown cell) )
            , ( "Home", go (Slots.home context cell) )
            , ( "End", go (Slots.end context cell) )
            , ( "Mod+Home", go (Slots.firstCell context) )
            , ( "Mod+End", go (Slots.lastCell context) )
            , ( "PageUp", period (Span.previous model.span model.shown) )
            , ( "PageDown", period (Span.next model.span model.shown) )
            ]
                ++ today

        select =
            SlotMsg (SlotSelect { anchor = cell, end = cell, slot = context.slot })
    in
    case model.selection of
        Just s ->
            if sameColumn s.anchor cell then
                let
                    create =
                        SlotMsg (SlotCreate (TimedAt (Slots.selectionTimes context.zone context.slot s)))
                in
                [ ( "ArrowUp", extend (Slots.up context cell) )
                , ( "ArrowDown", extend (Slots.down context cell) )
                , ( "Shift+ArrowUp", extend (Slots.up context cell) )
                , ( "Shift+ArrowDown", extend (Slots.down context cell) )
                , ( "ArrowLeft", NoOp )
                , ( "ArrowRight", NoOp )
                , ( "Enter", create )
                , ( " ", create )
                , ( "Escape", SlotMsg SlotCancel )
                ]

            else
                navigation

        Nothing ->
            if context.readOnly || not context.creatable then
                navigation

            else
                navigation
                    ++ [ ( "Enter", select )
                       , ( " ", select )
                       , ( "Shift+ArrowUp", startWith (Slots.up context cell) )
                       , ( "Shift+ArrowDown", startWith (Slots.down context cell) )
                       ]


{-| The keys of the event that holds the Tab stop. The view adds Enter for `onOpen`
after these, so a binding of Enter here (a drop) wins.

  - Up and Down: the event before and after in the same column (all-day bars: in
    their order); Left and Right: the event nearest in time in the nearest column
    with events; Home and End: the first and last event of the view.
  - Space picks the event up, unless it is locked or the grid read only (Space then
    presses the button, which opens it). While it is held: Up and Down move it by a
    slot, Left and Right by a column (an all-day bar by a day; past the first or last
    column shown into the period after or before, `GrabCarry`, at its first or last
    column), Shift+Up and Shift+Down move its end; Enter or Space drops it, Escape puts
    it back (in the period it was picked up in). Tab puts it back too (the view sends
    `GrabLeave` when the event loses the focus).
  - Left and Right are the columns' order, from the start of the page's direction:
    the view mirrors the keys in a right-to-left page (`View.onVisualKeys`), so they
    follow the screen there too.

-}
eventKeys : Context -> Model -> Spot -> List ( String, Msg )
eventKeys context model spot =
    case model.grab of
        Just g ->
            if g.key == spot.key then
                grabKeys context model g spot

            else
                []

        Nothing ->
            let
                go target =
                    case target of
                        Just s ->
                            GrabMsg (EventGo s.key)

                        Nothing ->
                            NoOp

                navigation =
                    [ ( "ArrowUp", go (Grab.previous context.spots spot) )
                    , ( "ArrowDown", go (Grab.next context.spots spot) )
                    , ( "ArrowLeft", go (Grab.nearestBeside context.spots -1 spot) )
                    , ( "ArrowRight", go (Grab.nearestBeside context.spots 1 spot) )
                    , ( "Home", go (Grab.first context.spots) )
                    , ( "End", go (Grab.last context.spots) )
                    ]
            in
            if spot.movable && not context.readOnly then
                navigation
                    ++ [ ( " "
                         , GrabMsg
                            (GrabStart
                                { key = spot.key
                                , title = spot.title
                                , place = spot.place
                                , length = lengthOf spot.when
                                , allDay = isAllDayOn spot.when
                                }
                            )
                         )
                       ]

            else
                navigation


grabKeys : Context -> Model -> Grab -> Spot -> List ( String, Msg )
grabKeys context model g spot =
    let
        move target =
            case target of
                Just place ->
                    GrabMsg (GrabTo place)

                Nothing ->
                    NoOp

        -- Left and Right past the first and last column shown carry the event into
        -- the period before or after, to its last or first column
        sideways bar direction =
            case Grab.moveSideways context bar direction g.to of
                Just place ->
                    GrabMsg (GrabTo place)

                Nothing ->
                    -- only a move that would leave the shown days goes on; a bar that
                    -- begins before them stays
                    case Grab.beyondEdge context bar direction g.to of
                        Just later ->
                            carry bar later

                        Nothing ->
                            NoOp

        carry bar later =
            let
                shown =
                    if later then
                        Span.next model.span model.shown

                    else
                        Span.previous model.span model.shown
            in
            case Grab.carry context (Span.dates model.span shown) bar later g.to of
                Just place ->
                    GrabMsg (GrabCarry { shown = shown, place = place, extra = spot.extra })

                Nothing ->
                    NoOp

        drop =
            GrabMsg (GrabDrop (grabTarget context.zone g))

        common =
            [ ( "Enter", drop ), ( " ", drop ), ( "Escape", GrabMsg GrabCancel ) ]
    in
    if spot.allDay then
        common
            ++ [ ( "ArrowLeft", sideways True -1 )
               , ( "ArrowRight", sideways True 1 )
               , ( "ArrowUp", NoOp )
               , ( "ArrowDown", NoOp )
               ]

    else
        common
            ++ [ ( "ArrowUp", move (Grab.moveVertical context -1 g.to) )
               , ( "ArrowDown", move (Grab.moveVertical context 1 g.to) )
               , ( "ArrowLeft", sideways False -1 )
               , ( "ArrowRight", sideways False 1 )
               , ( "Shift+ArrowUp", move (Grab.resizeEnd context -1 g.to) )
               , ( "Shift+ArrowDown", move (Grab.resizeEnd context 1 g.to) )
               ]


{-| Where a grab would be dropped, as the application will read it.
-}
grabTarget : Time.Zone -> Grab -> Placement
grabTarget zone g =
    case Grab.target zone g of
        Grab.TimedTarget t ->
            TimedAt t

        Grab.DaysTarget d ->
            AllDayOn d


lengthOf : Placement -> Int
lengthOf when =
    case when of
        TimedAt w ->
            Time.posixToMillis w.end - Time.posixToMillis w.start

        AllDayOn _ ->
            0


isAllDayOn : Placement -> Bool
isAllDayOn when =
    case when of
        TimedAt _ ->
            False

        AllDayOn _ ->
            True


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


{-| What the root's live region says, given the state of the events in words
(`""` for data, else "Loading events", the failure, "No events in this period"):
a step of a gesture alone (the keyboard's steps come one after the other, and the
events cannot change state under a gesture without saying so in their own notice);
otherwise the period just shown, if it moved, and then the state of its events, so a
new page that loads, fails or is empty is said together with the dates it shows.
-}
liveText : Locale -> Settings -> Model -> String -> String
liveText locale settings model remote =
    let
        note =
            noteText locale settings model
    in
    case model.note of
        Quiet ->
            remote

        NotePeriod ->
            String.trim (note ++ " " ++ remote)

        _ ->
            if note == "" then
                remote

            else
                note


{-| What the live region says about the last step, or `""`. Each slice writes the
texts of its own notes.
-}
noteText : Locale -> Settings -> Model -> String
noteText locale settings model =
    let
        zone =
            Settings.zone settings

        when =
            whenText locale settings
    in
    case model.note of
        Quiet ->
            ""

        NotePeriod ->
            periodText locale model

        NoteCarried ->
            case model.grab of
                Just g ->
                    periodText locale model
                        ++ " "
                        ++ g.title
                        ++ ", "
                        ++ when (grabTarget zone g)
                        ++ movedFrom locale settings g
                        ++ Locale.pick locale
                            { en = ". Enter to drop, Escape to put it back."
                            , nb = ". Enter for å slippe, Escape for å legge den tilbake."
                            }

                Nothing ->
                    ""

        NoteSelecting ->
            case model.selection of
                Just s ->
                    Locale.pick locale { en = "New event, ", nb = "Ny hendelse, " }
                        ++ when (TimedAt (Slots.selectionTimes zone s.slot s))
                        ++ Locale.pick locale
                            { en = ". Shift+Up and Shift+Down change it, Enter creates it, Escape cancels."
                            , nb = ". Shift+pil opp og Shift+pil ned endrer den, Enter oppretter den, Escape avbryter."
                            }

                Nothing ->
                    ""

        NoteCreated ->
            case model.finished of
                Just done ->
                    Locale.pick locale { en = "Creating a new event, ", nb = "Oppretter en ny hendelse, " } ++ when done.when ++ "."

                Nothing ->
                    ""

        NoteSelectionCancelled ->
            Locale.pick locale { en = "New event cancelled.", nb = "Ny hendelse avbrutt." }

        NoteGrabbed ->
            case model.grab of
                Just g ->
                    Locale.pick locale { en = "Picked up ", nb = "Plukket opp " }
                        ++ g.title
                        ++ ", "
                        ++ when (grabTarget zone g)
                        ++ (if Span.isMonth model.span then
                                Locale.pick locale
                                    { en = ". Arrow keys move it by a day or a week, Shift+Left and Shift+Right change its last day, Enter drops it, Escape cancels."
                                    , nb = ". Piltastene flytter den en dag eller en uke, Shift+pil venstre og Shift+pil høyre endrer siste dag, Enter slipper den, Escape avbryter."
                                    }

                            else if g.allDay then
                                Locale.pick locale
                                    { en = ". Left and Right move it a day, Enter drops it, Escape cancels."
                                    , nb = ". Pil venstre og høyre flytter den en dag, Enter slipper den, Escape avbryter."
                                    }

                            else
                                Locale.pick locale
                                    { en = ". Arrow keys move it, Shift+Up and Shift+Down change its end, Enter drops it, Escape cancels."
                                    , nb = ". Piltastene flytter den, Shift+pil opp og Shift+pil ned endrer slutten, Enter slipper den, Escape avbryter."
                                    }
                           )

                Nothing ->
                    ""

        NoteMoved ->
            case model.grab of
                Just g ->
                    g.title
                        ++ ", "
                        ++ when (grabTarget zone g)
                        ++ movedFrom locale settings g
                        ++ Locale.pick locale
                            { en = ". Enter to drop, Escape to cancel."
                            , nb = ". Enter for å slippe, Escape for å avbryte."
                            }

                Nothing ->
                    ""

        NoteDropped ->
            case model.finished of
                Just done ->
                    Locale.pick locale { en = "Moved to ", nb = "Flyttet til " } ++ when done.when ++ "."

                Nothing ->
                    ""

        NoteGrabCancelled ->
            Locale.pick locale { en = "Move cancelled.", nb = "Flytting avbrutt." }

        NoteUnavailable ->
            Locale.pick locale { en = "That time does not exist on this day.", nb = "Det tidspunktet finnes ikke denne dagen." }

        NoteEdge later ->
            edgeText locale later (holdsAtEdge model)

        NoteEdgePeriod later ->
            -- a mouse held past the edge has just shown this period
            periodText locale model ++ " " ++ edgeText locale later (holdsAtEdge model)


{-| "Showing 14 Dec to 18 Dec." for the period shown.
-}
periodText : Locale -> Model -> String
periodText locale model =
    let
        range =
            Span.range model.span model.shown

        shown =
            if Span.isMonth model.span then
                monthLabel locale model.shown

            else if range.from == range.to then
                dayLabel locale range.from

            else
                dayLabel locale range.from ++ " " ++ Locale.pick locale { en = "to", nb = "til" } ++ " " ++ dayLabel locale range.to
    in
    Locale.pick locale { en = "Showing ", nb = "Viser " } ++ shown ++ "."


{-| Whether the pointer's move goes on into the next period when it is held past the
edge (a mouse: `Drag.holdsAtEdge`).
-}
holdsAtEdge : Model -> Bool
holdsAtEdge model =
    case model.drag of
        Dragging d ->
            Drag.holdsAtEdge d.press

        _ ->
            False


{-| What a pointer's move held at the edge of the shown days says, spoken and drawn
beside the event (`later`: the last day shown). A mouse held there shows the next
period (`hold`); a finger or a pen goes to another period in two steps: dropped on
the edge, then moved on once the next period is shown. (The keyboard goes on into the
next period with Left and Right and never stops at the edge.)
-}
edgeText : Locale -> Bool -> Bool -> String
edgeText locale later hold =
    if hold then
        if later then
            Locale.pick locale
                { en = "Last day shown: hold here to show the next period, or drop it here."
                , nb = "Siste viste dag: hold her for å vise neste periode, eller slipp den her."
                }

        else
            Locale.pick locale
                { en = "First day shown: hold here to show the previous period, or drop it here."
                , nb = "Første viste dag: hold her for å vise forrige periode, eller slipp den her."
                }

    else if later then
        Locale.pick locale
            { en = "Last day shown: drop it here, then show the next period to move it further."
            , nb = "Siste viste dag: slipp den her, og vis så neste periode for å flytte den videre."
            }

    else
        Locale.pick locale
            { en = "First day shown: drop it here, then show the previous period to move it further."
            , nb = "Første viste dag: slipp den her, og vis så forrige periode for å flytte den videre."
            }



-- SHOWN DAYS


{-| Shows the period around a date. Leaves a selection or a grab.
-}
showDate : Date -> State -> State
showDate date (State model) =
    State
        { model
            | shown = date
            , selection = Nothing
            , grab = Nothing
            , drag = Idle
            , overflow = Nothing
            , day =
                -- a focused day of a month is kept only in the new month
                case model.day of
                    Just day ->
                        if Date.startOfMonth day == Date.startOfMonth date then
                            Just day

                        else
                            Nothing

                    Nothing ->
                        Nothing
        }


{-| Shows the next period: the same step as PageDown.
-}
showNext : State -> State
showNext (State model) =
    showDate (Span.next model.span model.shown) (State model)


{-| Shows the previous period: the same step as PageUp.
-}
showPrevious : State -> State
showPrevious (State model) =
    showDate (Span.previous model.span model.shown) (State model)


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
            focusEventOf model key

        _ ->
            if Span.isMonth model.span then
                Internal.focusFirst [ dayId model.id (dayTabStop model), model.id ] NoOp

            else
                focusSlots model


focusSlots : Model -> Cmd Msg
focusSlots model =
    case model.cell of
        Just cell ->
            focusClear model.id [ cellId model.id cell, model.id ]

        Nothing ->
            Internal.focus model.id NoOp


{-| The day of a month that holds the Tab stop of the days: the last focused day
when it is shown, else the shown date (today after `showDate today`). One rule for the
view and for `focus`, which has no settings (`showDate` forgets a day outside the new
month, so the stop never stays on a muted day of another month).
-}
dayTabStop : Model -> Date
dayTabStop model =
    let
        range =
            Span.range model.span model.shown
    in
    case model.day of
        Just day ->
            if Date.compare day range.from /= LT && Date.compare day range.to /= GT then
                day

            else
                model.shown

        Nothing ->
            model.shown


{-| Scrolls the body so the hour that holds a minute of the day is at its top, under
the sticky header and the all-day row. While that hour is not on the page (the grid is not drawn yet), it is
tried again for a while: see `updateReveal`.
-}
reveal : Int -> State -> Cmd Msg
reveal minuteOfTheDay (State model) =
    Time.now
        |> Task.perform
            (\now ->
                RevealMsg
                    (RevealAsked
                        { row = clamp 0 1380 ((minuteOfTheDay // 60) * 60)
                        , asked = Time.posixToMillis now
                        , tries = 1
                        , top = 0
                        }
                    )
            )


{-| Looks for the hour of a reveal: where the body has to be scrolled for it, or that it is
not on the page. Every measure takes a frame of its own, so the body can be scrolled
between two of them (by another reveal): then they do not belong together, and it measures
again.
-}
tryReveal : String -> Reveal -> Task.Task Never RevealMsg
tryReveal id r =
    -- the sideways scroll stays where it is (a week of resources is wider than the body)
    Task.map5
        (\viewport row head pinned after ->
            { x = after.viewport.x
            , y = viewport.viewport.y + row.element.y - head.element.y - head.element.height - pinned
            , still = abs (after.viewport.y - viewport.viewport.y) < 1
            }
        )
        (Dom.getViewportOf (bodyId id))
        (Dom.getElement (rowId id r.row))
        (Dom.getElement (headId id))
        (pinnedHeight id)
        (Dom.getViewportOf (bodyId id))
        |> Task.andThen
            (\to ->
                if to.still || r.tries >= 100 then
                    Task.succeed (RevealFound r.asked { x = to.x, y = to.y })

                else
                    Task.mapError never (tryReveal id { r | tries = r.tries + 1 })
            )
        |> Task.onError (\_ -> scrolledTo id |> Task.map (\top -> RevealWaiting { r | top = top }))


{-| How far down the body is scrolled; 0 while there is no body.
-}
scrolledTo : String -> Task.Task Never Float
scrolledTo id =
    Dom.getViewportOf (bodyId id)
        |> Task.map (\v -> v.viewport.y)
        |> Task.onError (\_ -> Task.succeed 0)


{-| A reveal that waits for the grid: ten times a second for ten seconds (data on its
way), until its hour is on the page. It gives up when a newer reveal has been heard
from, and when the body has been scrolled since the last try, by the person or by a
focus.
-}
updateReveal : RevealMsg -> Model -> ( Model, Cmd Msg )
updateReveal msg model =
    case msg of
        RevealAsked r ->
            if r.asked < model.revealed then
                ( model, Cmd.none )

            else
                ( { model | revealed = r.asked }, tryReveal model.id r |> Task.perform RevealMsg )

        RevealFound asked to ->
            if asked < model.revealed then
                -- a newer one was sent while this one measured
                ( model, Cmd.none )

            else
                ( { model | revealed = asked }
                , Dom.setViewportOf (bodyId model.id) to.x to.y |> Task.attempt (\_ -> RevealMsg (RevealDone asked))
                )

        RevealDone asked ->
            ( { model | revealed = max asked model.revealed }, Cmd.none )

        RevealWaiting r ->
            if r.asked < model.revealed || r.tries >= 100 then
                ( model, Cmd.none )

            else
                ( { model | revealed = r.asked }
                , Process.sleep 100 |> Task.perform (\_ -> RevealMsg (RevealAgain { r | tries = r.tries + 1 }))
                )

        RevealAgain r ->
            if r.asked < model.revealed then
                ( model, Cmd.none )

            else
                ( model
                , scrolledTo model.id
                    |> Task.andThen
                        (\top ->
                            if abs (top - r.top) >= 1 then
                                Task.succeed (RevealDone r.asked)

                            else
                                tryReveal model.id r
                        )
                    |> Task.perform RevealMsg
                )


{-| Focuses an event by its key.
-}
focusEvent : String -> State -> Cmd Msg
focusEvent key (State model) =
    focusEventOf model key


{-| Focuses an event; in a month, an event that is not drawn (hidden behind "+n
more", or gone after a refresh) gives the focus to the day Tab stop instead of the root.
-}
focusEventOf : Model -> String -> Cmd Msg
focusEventOf model key =
    if Span.isMonth model.span then
        Internal.focusFirst [ eventDomId model.id key, dayId model.id (dayTabStop model), model.id ] NoOp

    else
        focusClear model.id [ eventDomId model.id key, model.id ]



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


{-| The sticky header of the slot grid (a row, or the rowgroup of a split header).
-}
headId : String -> String
headId id =
    id ++ "-head"


{-| The all-day row, while it stays under the header (see `pinnedHeight`).
-}
allDayRowId : String -> String
allDayRowId id =
    id ++ "-all-day"


{-| A mark inside an event's button that says it is an all-day bar, from the button's id.
-}
barMarkId : String -> String
barMarkId target =
    target ++ "-bar"


{-| The corner of the header, as wide as the sticky hours.
-}
cornerId : String -> String
cornerId id =
    id ++ "-corner"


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
    cellIdOf id (columnIdPart cell.date cell.resource) cell.minute


{-| A slot cell's id from the part that names its column (`columnIdPart`), as the
lazy rows of the view build it from plain text.
-}
cellIdOf : String -> String -> Int -> String
cellIdOf id column minute =
    id ++ "-cell-" ++ column ++ "-" ++ String.fromInt minute


{-| The part of a cell id that names its column: the epoch day and the resource key,
percent-encoded (so it holds no space, comma, colon or slash).
-}
columnIdPart : Date -> Maybe String -> String
columnIdPart date resource =
    String.fromInt (Date.toEpochDay date) ++ "-" ++ Internal.percentEncode (Maybe.withDefault "" resource)


{-| An event's button.
-}
eventDomId : String -> String -> String
eventDomId id key =
    id ++ "-event-" ++ Internal.percentEncode key


{-| The key of a "+n" button of hidden events: it takes part in the roving of the
events like an event (its DOM id is `eventDomId` of it), so arrow keys reach it. It
starts with a control character, so it never meets the key of an application's id.
-}
moreKey : Cell -> String
moreKey cell =
    "\u{0001}more-"
        ++ String.fromInt (Date.toEpochDay cell.date)
        ++ "-"
        ++ Maybe.withDefault "" cell.resource
        ++ "-"
        ++ String.fromInt cell.minute


{-| A day of a month (`TimeGrid.month`).
-}
dayId : String -> Date -> String
dayId id date =
    id ++ "-day-" ++ String.fromInt (Date.toEpochDay date)


{-| The "+n more" / "Show fewer" button of the all-day row.
-}
allDayToggleId : String -> String
allDayToggleId id =
    id ++ "-all-day-toggle"


{-| The list of hidden events a "+n" button opens.
-}
moreListId : String -> String
moreListId id =
    id ++ "-more-list"


{-| The actions menu of the events (`TimeGrid.menu`); the ids of its parts start with it.
Outside the events' `id-event-...` ids, so no event key can give one of them.
-}
menuId : String -> String
menuId id =
    id ++ "-actions"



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


{-| "March 2026" / "mars 2026".
-}
monthLabel : Locale -> Date -> String
monthLabel locale date =
    Locale.monthLong locale (Date.month date) ++ " " ++ String.fromInt (Date.year date)


{-| A time in words: "Tuesday 15 December, 10:00 to 11:30", across midnight with both
days, and "Tuesday 15 December to Thursday 17 December" for whole days.
-}
whenText : Locale -> Settings -> Placement -> String
whenText locale settings placement =
    let
        to =
            " " ++ Locale.pick locale { en = "to", nb = "til" } ++ " "
    in
    case placement of
        TimedAt w ->
            let
                zone =
                    Settings.zone settings

                startDay =
                    Date.fromPosix zone w.start

                endDay =
                    Date.fromPosix zone w.end
            in
            if startDay == endDay then
                dayLabel locale startDay ++ ", " ++ timeText settings w.start ++ to ++ timeText settings w.end

            else
                dayLabel locale startDay ++ ", " ++ timeText settings w.start ++ to ++ dayLabel locale endDay ++ ", " ++ timeText settings w.end

        AllDayOn d ->
            if d.from == d.to then
                dayLabel locale d.from

            else
                dayLabel locale d.from ++ to ++ dayLabel locale d.to


{-| ", moved from 10:00" (with the day or the resource when they changed), ", end moved
from 11:30" after a resize, or nothing when the grab is back where it was.
-}
movedFrom : Locale -> Settings -> Grab -> String
movedFrom locale settings g =
    let
        zone =
            Settings.zone settings

        fromDay =
            Wall.dayOf g.from.start

        sameDay =
            fromDay == Wall.dayOf g.to.start

        at wall =
            timeText settings (Wall.toMoment zone wall)
    in
    if g.to.start /= g.from.start || g.to.resource /= g.from.resource then
        Locale.pick locale { en = ", moved from ", nb = ", flyttet fra " }
            ++ (if g.allDay then
                    dayLabel locale fromDay

                else if sameDay then
                    at g.from.start

                else
                    dayLabel locale fromDay ++ ", " ++ at g.from.start
               )

    else if g.to.end /= g.from.end then
        Locale.pick locale { en = ", end moved from ", nb = ", slutten flyttet fra " } ++ at g.from.end

    else
        ""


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
