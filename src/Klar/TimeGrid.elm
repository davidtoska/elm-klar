module Klar.TimeGrid exposing
    ( view
    , State, init, Msg, update
    , Span, day, days, workWeek, week, showDate, setSpan, visibleRange
    , focus, reveal, focusEvent
    , Event, timed, allDay
    , EventAttribute, resource, detail, tone, category, tentative, muted, pending, locked
    , Attribute, eventIds, events, resources, hours, slotMinutes, maxHeight, onOpen, onRetry, readOnly, ariaLabel, settings
    , Change, change, changeEvent, changeWhen, changeResource, When(..)
    )

{-| A day, work week or week of hours with events placed by their time, optionally
split into resources (rooms, people, machines) as columns: the scheduling surface of a
booking, staffing or meeting application.

Use when: people see what is booked by the hour, open an event, and create, move or resize one.
Do not use when: you choose a day or a period, or mark days of a month; use `Klar.Calendar`.
Quick path: `init`, `showDate`, `update`, `change`, `view` with `events`

    import Klar.TimeGrid as TimeGrid

    -- model: grid : TimeGrid.State, bookings : { range : { from : Date, to : Date }, data : Remote (List Booking) }
    -- init: TimeGrid.init "room-bookings" |> TimeGrid.showDate today
    GridMsg m ->
        let
            ( grid, cmd ) =
                TimeGrid.update m model.grid

            next =
                { model | grid = grid }
        in
        case TimeGrid.change bookingIds model.grid grid of
            Just c ->
                applyAsPending c next |> saveWith c (Cmd.map GridMsg cmd)

            Nothing ->
                refetchIfRangeChanged model next (Cmd.map GridMsg cmd)

    -- view
    TimeGrid.view GridMsg
        [ TimeGrid.ariaLabel "Room bookings"
        , TimeGrid.settings model.settings
        , TimeGrid.eventIds bookingIds
        , TimeGrid.events model.bookings.range (Remote.map (List.map toEvent) model.bookings.data)
        , TimeGrid.hours { from = 7, to = 19 }
        , TimeGrid.slotMinutes 15
        , TimeGrid.onOpen OpenBooking
        , TimeGrid.onRetry RetryBookings
        ]
        model.grid

The grid never owns the events: they stay the application's records, and the state
holds only what the user is doing (the shown days, the focus, a gesture in progress).
A finished gesture is a `Change`, read by comparing the states before and after
`update`; the application applies it (usually as a `pending` draft) and saves it. If
it does nothing, the event springs back.

Times are moments in and moments out; the grid lays them out on the wall clock of the
zone in the settings. Give it a zone with its changes of the clock (`Time.customZone`
with eras, see `Klar.Settings.withZone`): `Time.here` has none, so a day the clock
changes would be drawn with one offset.


# View

@docs view


# State

@docs State, init, Msg, update


# Shown days

@docs Span, day, days, workWeek, week, showDate, setSpan, visibleRange


# Focus and scroll

@docs focus, reveal, focusEvent


# Events

@docs Event, timed, allDay
@docs EventAttribute, resource, detail, tone, category, tentative, muted, pending, locked


# Attributes

@docs Attribute, eventIds, events, resources, hours, slotMinutes, maxHeight, onOpen, onRetry, readOnly, ariaLabel, settings


# Reading a finished gesture

@docs Change, change, changeEvent, changeWhen, changeResource, When

-}

import Html exposing (Html)
import Klar.Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Remote exposing (Remote)
import Klar.Settings exposing (Settings)
import Klar.Theme exposing (Tone)
import Klar.TimeGrid.Core as Core
import Klar.TimeGrid.Span as Span
import Klar.TimeGrid.View as View
import Time



-- VIEW


{-| Draws the grid: the day headers, the all-day row, the hours of the shown days in
slots, the events placed by their time (side by side where they overlap), and the now
line. The grid works in every state of the events: while they load, after a failure
(with Try again from `onRetry`) and with old data, the slots stay usable.
-}
view : (Msg -> msg) -> List (Attribute id msg) -> State -> Html msg
view toMsg attributes state =
    View.view toMsg (List.foldl (\(Attribute f) c -> f c) Core.defaultConfig attributes) state



-- STATE


{-| What the user is doing: the shown days, the keyboard focus and a gesture in
progress. Never the events.
-}
type alias State =
    Core.State


{-| A grid with the given DOM id (unique on the page). It shows the work week of
3 January 2000 until `showDate` is called; call it with today at init.
-}
init : String -> State
init =
    Core.init


{-| The messages of the grid. Wrap them in one constructor of your own `Msg`.
-}
type alias Msg =
    Core.Msg


{-| Handles a message: the keyboard, the pointer and the period. Map the command with
your constructor; it moves the browser focus.
-}
update : Msg -> State -> ( State, Cmd Msg )
update =
    Core.update



-- SHOWN DAYS


{-| How many days the grid shows around the shown date.
-}
type alias Span =
    Span.Span


{-| The shown date.
-}
day : Span
day =
    Span.day


{-| A number of days from the shown date, 1 to 14 (a number outside is held to it).
-}
days : Int -> Span
days =
    Span.days


{-| Monday to Friday of the week that holds the shown date. The default.
-}
workWeek : Span
workWeek =
    Span.workWeek


{-| Seven days from the given weekday, holding the shown date.
-}
week : Time.Weekday -> Span
week =
    Span.week


{-| Shows the period that holds a date. Leaves a gesture in progress.
-}
showDate : Date -> State -> State
showDate =
    Core.showDate


{-| Shows another span around the shown date. Leaves a gesture in progress.
-}
setSpan : Span -> State -> State
setSpan =
    Core.setSpan


{-| The first and last date shown (inclusive). Compare it before and after `update`
to fetch the events of a new period.
-}
visibleRange : State -> { from : Date, to : Date }
visibleRange =
    Core.visibleRange



-- FOCUS


{-| Moves the browser focus back to the grid: the event or slot that was focused
last, else the root.
-}
focus : State -> Cmd Msg
focus =
    Core.focus


{-| Scrolls the body so the hour that holds a minute of the day (0 to 1439) is at
its top, for "open at 08:00": `TimeGrid.reveal 480 grid`. Nothing happens when that
hour is not shown.
-}
reveal : Int -> State -> Cmd Msg
reveal =
    Core.reveal


{-| Focuses an event by its id, for after the application has saved a change.
-}
focusEvent : Ids id -> id -> State -> Cmd Msg
focusEvent ids id =
    Core.focusEvent (Ids.toKey ids id)



-- EVENTS


{-| An event of the application, made with `timed` or `allDay`.
-}
type alias Event id =
    Core.Event id


{-| An event at a time: from `start` to `end`. One of 24 hours or more is drawn in
the all-day row.
-}
timed : id -> { title : String, start : Time.Posix, end : Time.Posix } -> List EventAttribute -> Event id
timed id data attributes =
    Core.Event { id = id, title = data.title, when = Core.TimedAt { start = data.start, end = data.end }, extra = extra attributes }


{-| An event over whole days, from `from` to `to` inclusive, drawn in the all-day row.
-}
allDay : id -> { title : String, from : Date, to : Date } -> List EventAttribute -> Event id
allDay id data attributes =
    Core.Event { id = id, title = data.title, when = Core.AllDayOn { from = data.from, to = data.to }, extra = extra attributes }


extra : List EventAttribute -> Core.Extra
extra attributes =
    List.foldl (\(Core.EventAttribute f) e -> f e) Core.defaultExtra attributes


{-| A setting of one event: its resource, a detail line, its look.
-}
type alias EventAttribute =
    Core.EventAttribute


{-| The resource (room, person, machine) the event belongs to, with the `Ids` of the
resources. Only used with `resources`.
-}
resource : Ids r -> r -> EventAttribute
resource ids value =
    Core.EventAttribute (\e -> { e | resource = Just (Ids.toKey ids value) })


{-| A second line under the title, such as the organiser.
-}
detail : String -> EventAttribute
detail text =
    Core.EventAttribute (\e -> { e | detail = Just text })


{-| The color of the event, as a tone. The default is the primary look.
-}
tone : Tone -> EventAttribute
tone value =
    Core.EventAttribute (\e -> { e | tone = Just value })


{-| The color of the event, as one of the eight categorical colors of the charts
(0 to 7; a number outside is held to it).
-}
category : Int -> EventAttribute
category n =
    Core.EventAttribute (\e -> { e | category = Just (clamp 0 7 n) })


{-| Not confirmed yet: drawn outlined with a pattern, and said.
-}
tentative : EventAttribute
tentative =
    Core.EventAttribute (\e -> { e | tentative = True })


{-| Declined or cancelled: drawn struck through, and said.
-}
muted : EventAttribute
muted =
    Core.EventAttribute (\e -> { e | muted = True })


{-| A change of the application that is being saved: drawn dashed, and said.
-}
pending : EventAttribute
pending =
    Core.EventAttribute (\e -> { e | pending = True })


{-| This event cannot be moved or resized (it can still be opened).
-}
locked : EventAttribute
locked =
    Core.EventAttribute (\e -> { e | locked = True })



-- ATTRIBUTES


{-| A setting of the grid. The last one of a kind wins.
-}
type Attribute id msg
    = Attribute (Core.Config id msg -> Core.Config id msg)


{-| The `Ids` of the events, which turn their ids into keys and back. Needed to draw
events.
-}
eventIds : Ids id -> Attribute id msg
eventIds ids =
    Attribute (\c -> { c | eventIds = Just ids })


{-| The events and the range of dates they were fetched for. Data for another range
than `visibleRange` is drawn as loading, so last week's events are never drawn on
this week. Without it the grid has no events and says nothing about them.
-}
events : { from : Date, to : Date } -> Remote (List (Event id)) -> Attribute id msg
events range remote =
    Attribute (\c -> { c | events = Just { range = range, remote = remote } })


{-| Splits each day into one column per resource, in the order given.
-}
resources : Ids r -> List { id : r, label : String } -> Attribute id msg
resources ids list =
    Attribute (\c -> { c | resources = List.map (\r -> { key = Ids.toKey ids r.id, label = r.label }) list })


{-| The hours shown, whole hours with `0 <= from < to <= 24`. Default 0 to 24; other
values draw 0 to 24 with a visible warning.
-}
hours : { from : Int, to : Int } -> Attribute id msg
hours value =
    Attribute (\c -> { c | hours = value })


{-| The length of a slot in minutes: 5, 10, 15, 20, 30 or 60. Default 30; any other
value draws 30 with a visible warning.
-}
slotMinutes : Int -> Attribute id msg
slotMinutes value =
    Attribute (\c -> { c | slotMinutes = value })


{-| The height in pixels inside which the hours scroll. By default the grid is as tall
as its hours.
-}
maxHeight : Int -> Attribute id msg
maxHeight value =
    Attribute (\c -> { c | maxHeight = Just value })


{-| Opens an event: a click on it, or Enter. Receives the event's id.
-}
onOpen : (id -> msg) -> Attribute id msg
onOpen toMsg =
    Attribute (\c -> { c | onOpen = Just toMsg })


{-| Fetches the events again after a failure.
-}
onRetry : msg -> Attribute id msg
onRetry msg =
    Attribute (\c -> { c | onRetry = Just msg })


{-| No create, move or resize at all; events can still be opened. Default `False`.
-}
readOnly : Bool -> Attribute id msg
readOnly value =
    Attribute (\c -> { c | readOnly = value })


{-| The accessible name of the slot grid, such as "Room bookings". Never shown.
-}
ariaLabel : String -> Attribute id msg
ariaLabel value =
    Attribute (\c -> { c | ariaLabel = value })


{-| The language, the zone, today and now (the now line) of the application. Default
`Settings.default`: English, UTC, no now line.
-}
settings : Settings -> Attribute id msg
settings value =
    Attribute (\c -> { c | settings = value })



-- CHANGES


{-| A finished gesture: a new event, or an event moved or resized.
-}
type Change id
    = Change { event : Maybe id, when : When, resource : Maybe String }


{-| The time of an event as a change gives it.
-}
type When
    = Timed { start : Time.Posix, end : Time.Posix }
    | AllDay { from : Date, to : Date }


{-| The gesture that finished in one `update`, read from the states before and after
it; `Nothing` when none did. An event id that `Ids` does not know gives `Nothing`.
-}
change : Ids id -> State -> State -> Maybe (Change id)
change ids (Core.State before) (Core.State after) =
    if after.serial /= before.serial + 1 then
        Nothing

    else
        after.finished
            |> Maybe.andThen
                (\done ->
                    let
                        when =
                            case done.when of
                                Core.TimedAt w ->
                                    Timed w

                                Core.AllDayOn d ->
                                    AllDay d
                    in
                    case done.event of
                        Just key ->
                            Ids.fromKey ids key
                                |> Maybe.map (\id -> Change { event = Just id, when = when, resource = done.resource })

                        Nothing ->
                            Just (Change { event = Nothing, when = when, resource = done.resource })
                )


{-| The event that was moved or resized; `Nothing` for a new event.
-}
changeEvent : Change id -> Maybe id
changeEvent (Change c) =
    c.event


{-| The new time.
-}
changeWhen : Change id -> When
changeWhen (Change c) =
    c.when


{-| The resource of the new time, with the `Ids` of the resources; `Nothing` without
resources (or for a key the `Ids` do not know).
-}
changeResource : Ids r -> Change id -> Maybe r
changeResource ids (Change c) =
    Maybe.andThen (Ids.fromKey ids) c.resource
