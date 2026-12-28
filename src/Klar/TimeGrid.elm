module Klar.TimeGrid exposing
    ( view
    , State, init, Msg, update
    , Span, day, days, workWeek, week, month, showDate, showNext, showPrevious, setSpan, visibleRange
    , focus, reveal, focusEvent
    , Event, event
    , EventAttribute, resource, detail, tone, category, color, tentative, declined, cancelled, pending, locked, keepInSight, background
    , Attribute, remote, resources, hours, workingHours, resourceWorkingHours, slotMinutes, maxHeight, onOpen, onOpenDay, menu, onRetry, readOnly, creatable, ariaLabel, settings
    , Change, change, changeEvent, changeWhen, changeResource, When(..), withdraw
    )

{-| A day, work week or week of hours with events placed by their time, optionally
split into resources (rooms, people, machines) as columns, or a month of days with
the same events as chips and bars (`month`): the scheduling surface of a booking,
staffing or meeting application.

Use when: people see what is booked by the hour or the month, open an event, and create, move or resize one.
Do not use when: you choose a day or a period, or mark days of a month; use `Klar.Calendar`.
Quick path: `init`, `setSpan`, `showDate`, `update`, `change`, `view` with `remote`

    import Klar
    import Klar.TimeGrid as TimeGrid

    -- model: grid : TimeGrid.State
    --        bookings : { range : { from : Date, to : Date }, data : Remote (List Booking) }
    --        saving : Maybe (TimeGrid.Change BookingId)
    -- init:  TimeGrid.init "room-bookings" |> TimeGrid.setSpan TimeGrid.day |> TimeGrid.showDate today
    -- (without setSpan it is a work week: every resource then has a column in each of five days)
    -- a booking is the application's record: { id, title, start, end, room, organiser }
    toEvent b =
        TimeGrid.event b.id
            { title = b.title, when = TimeGrid.Timed { start = b.start, end = b.end } }
            [ TimeGrid.resource roomIds b.room, TimeGrid.detail b.organiser ]

    -- update
    GridMsg m ->
        let
            ( grid, cmd ) =
                TimeGrid.update m model.grid

            gridCmd =
                Cmd.map GridMsg cmd
        in
        case TimeGrid.change bookingIds model.grid grid of
            Just c ->
                -- changeEvent is Nothing for a new event; changeWhen is a When,
                -- drawn back as a pending draft with TimeGrid.event until saved
                ( { model | grid = grid, saving = Just c }
                , Cmd.batch
                    [ gridCmd
                    , saveBooking (TimeGrid.changeEvent c) (TimeGrid.changeWhen c) (TimeGrid.changeResource roomIds c)
                    ]
                )

            Nothing ->
                ( { model | grid = grid }
                , if TimeGrid.visibleRange grid /= TimeGrid.visibleRange model.grid then
                    Cmd.batch [ gridCmd, fetchBookings (TimeGrid.visibleRange grid) ]

                  else
                    gridCmd
                )

    Saved (Ok booking) ->
        ( { model | saving = Nothing }, Cmd.map GridMsg (TimeGrid.focusEvent bookingIds booking.id model.grid) )

    RetryBookings ->
        -- Try again goes away with the failure: put the focus back on the grid
        ( model, Cmd.batch [ fetchBookings (TimeGrid.visibleRange model.grid), Klar.focus "room-bookings" NoOp ] )

    ShowNext ->
        let
            grid =
                TimeGrid.showNext model.grid
        in
        ( { model | grid = grid }, fetchBookings (TimeGrid.visibleRange grid) )

    -- view
    TimeGrid.view GridMsg
        [ TimeGrid.ariaLabel "Room bookings"
        , TimeGrid.settings model.settings
        , TimeGrid.remote bookingIds model.bookings.range (Remote.map (List.map toEvent) model.bookings.data)
        , TimeGrid.resources roomIds [ { id = Oak, label = "Oak" }, { id = Elm, label = "Elm" } ]
        , TimeGrid.hours { from = 7, to = 19 }
        , TimeGrid.slotMinutes 15
        , TimeGrid.onOpen OpenBooking
        , TimeGrid.onRetry RetryBookings
        ]
        model.grid

`saveBooking` and `fetchBookings` are the application's own requests. A draft of the
change being saved is the same constructor with the change's time:
`TimeGrid.event id { title = b.title, when = TimeGrid.changeWhen c } [ TimeGrid.pending ]`,
drawn in place of the booking it moves.

The same grid shows a month of the same events when the application sets the span
to `month`, with the same view call and the same fetch on a new `visibleRange`:

    ShowMonth ->
        let
            grid =
                TimeGrid.setSpan (TimeGrid.month Time.Mon) model.grid
        in
        ( { model | grid = grid }, fetchBookings (TimeGrid.visibleRange grid) )

The grid draws no toolbar, title or Previous and Next buttons in any span, the month
included: the period shown is the application's, set from its own controls (a
`Klar.Toolbar`, a `Klar.Calendar`) with `showPrevious`, `showNext`, `showDate` and
`setSpan`, each followed by a fetch of the new `visibleRange`, as `ShowNext` above.
The keyboard still goes past the edge of the period without them (PageUp and
PageDown, and an arrow out of the shown days, show the period before or after), so
compare `visibleRange` after every `update` as above, and fetch when it changes.

A calendar that only shows a date per record (planned arrivals) is a read-only month of
`AllDay` events, started with `TimeGrid.init "arrivals" |> TimeGrid.setSpan (TimeGrid.month Time.Mon)`:

    toEvent arrival =
        TimeGrid.event arrival.id
            { title = arrival.supplier, when = TimeGrid.AllDay { from = arrival.date, to = arrival.date } }
            []

    TimeGrid.view GridMsg
        [ TimeGrid.readOnly True
        , TimeGrid.settings model.settings
        , TimeGrid.remote arrivalIds model.range (Remote.map (List.map toEvent) model.arrivals)
        , TimeGrid.onOpen OpenArrival
        ]
        model.grid

The grid never owns the events: they stay the application's records, and the state
holds only what the user is doing (the shown days, the focus, a gesture in progress).
A finished gesture is a `Change`, read by comparing the states before and after
`update`; the application applies it (usually as a `pending` draft) and saves it. If
it does nothing, the event springs back.

A gesture is made with the keyboard, by dragging with a mouse, finger or pen, or by
a mouse click on an empty slot, which makes an event of one slot there (a tap of a
finger does not, so a scroll that stops makes nothing).

The keyboard has two Tab stops, the events and the slots, each roving:

  - **Events**: Up and Down go to the event before or after in the same column (all-day
    bars: in their order), Left and Right to the nearest event in time in the next
    column that has events, Home and End to the first and last event. Enter opens the
    event (`onOpen`). Space picks it up; on a `locked` event or in a `readOnly` grid
    Space presses the button instead, which opens it. While a timed event is held, Up
    and Down move it by a slot, Left and Right by a column (day or resource), and
    Shift+Up and Shift+Down change its end by a slot; a held all-day bar moves only by
    a day, with Left and Right. Enter or Space drops it (a `Change`), Escape puts it
    back, and so does Tab. With `menu`, the context menu key or Shift+F10 opens the
    event's actions.
  - **Slots**: the arrows move by a slot and a column, Home and End go to the first
    and last slot of the column, Ctrl+Home and Ctrl+End (Cmd on a Mac) to the first
    and last cell, PageUp and PageDown to the period before and after, `t` to today
    (when the `settings` have a today). Unless the grid is `readOnly`, Enter or Space
    starts a new event of one slot (Shift+Up or Shift+Down: of two); Up and Down (with
    or without Shift) then move its end, Enter or Space creates it (a `Change` with no
    event), Escape cancels. With `onOpenDay`, Shift+Enter opens the slot's day.

Each step is said in the grid's live region, with the keys that go on ("Enter to
drop, Escape to cancel").

Space is read by its key value `" "` (a real keyboard gives that). A browser test that
sends keys through the DevTools protocol must send Space as
`Input.dispatchKeyEvent { type: 'keyDown', key: ' ', text: ' ', unmodifiedText: ' ' }`
(then the `keyUp`) with no `code`: an event with `key: 'Space'`, or only a `code`, is
not Space to the grid.

An event moves to any day and resource, with the arrow keys or the pointer, also past
the days shown. A held event that goes Left or Right past the first or last column
shows the period before or after (the same step as PageUp and PageDown, so the
application sees `visibleRange` change and fetches it) and stays held there, in its
last or first column, drawn by the grid until it is dropped; Escape puts it back and
shows the period it was picked up in again. A mouse drag held past the edge for a
moment shows the next period the same way, and again after the mouse moves on past the
edge (a window that loses the mouse never pages on by itself). A
finger or a pen stops at the edge and says so (spoken, and in a note beside the
event): drop it on that day, then go on in the next period. Either way the drop is
one `Change`; its draft is drawn in the new period even when the application's events
of that period do not hold the booking (add the draft to them until it is saved).

Left and Right follow the screen: in a right-to-left page the first column is on the
right, and Right goes to the column before (the WAI-ARIA grid practice). A pointer
drag follows the page the same way. The direction is the nearest `dir` attribute
around the grid (`dir="rtl"` on the page or a container); `direction: rtl` set only in
CSS is not seen.

A held event is always drawn, even where the events of its period would put it behind
"+n" or in the collapsed all-day lanes (the row then opens), so it keeps the focus.

Overlapping timed events go side by side in columns, every one drawn, up to a number
of columns per overlapping group: 6 with one day column, 5 with up to 3, 4 with up to
7 (a week), else 3. A group that needs more draws one column fewer and puts a "+n"
button in the last (its accessible name says "n more events" and the time, such as
"2 more events, Tuesday 15 December 10:00–11:05"). It is a stop of the events' arrow
keys (Down from the last event of the group), and Enter, Space or a click opens a list
of the hidden events, where a pick opens one (`onOpen`). No event is dropped: each is
drawn or listed there. The event of the last move or resize is never put behind "+n":
one just dropped (by keyboard or pointer) into a full group is drawn in the group's
last drawn column, and the event that was there goes into the list, so the focus stays
on the moved event. An event with `keepInSight` is drawn before the others of its group.
Focus alone changes no layout. A browser test that looks for a hidden event looks in the "+n" list (the
button's text is "+2", not "+2 more").

Times are moments in and moments out; the grid lays them out on the wall clock of the
zone in the settings. Give it a zone with its changes of the clock (`Time.customZone`
with eras, see `Klar.Settings.withZone`): `Time.here` has none, so a day the clock
changes would be drawn with one offset. The eras go newest first, and each era's
`offset` applies from its `start` on (the first argument of `Time.customZone` is the
offset before the oldest era). An era of `Time.customZone` applies from the
minute _after_ its `start`, so give the minute of the change minus one; a `start` at
the first minute of the new offset puts every change of the clock one minute late:

    -- the clock goes to UTC+2 at 01:00 UTC on 29 March 2026 (minute 29579100 since
    -- the epoch) and back to UTC+1 at 01:00 UTC on 25 October (minute 29881500)
    Time.customZone 60
        [ { start = 29881500 - 1, offset = 60 }
        , { start = 29579100 - 1, offset = 120 }
        ]

**Stable names and ids.** Browser tests of an application may find an event by its
button's name or id; both are stable:

  - **Id**: the grid's id (`init`), `-event-`, and the key of the event's id in
    its `Ids` (`Ids.toKey`), percent-encoded: event `"b-17"` of grid
    `"room-bookings"` is `room-bookings-event-b-17`; a key `"a b"` gives
    `room-bookings-event-a%20b`. The same in a `month` (the head piece of a bar).
  - **Name** (`aria-label`), the parts joined by ", ", empty ones left out: the title;
    the time; the resource's label (with `resources`, in the hours only); the `detail`;
    then the words for `tentative`, `declined`, `cancelled`, `locked` ("read only",
    in the hours only), `pending` ("saving"), and, in the hours only, "continues" on an event
    drawn in more than one piece (a timed event over midnight, or any event that
    goes on past the first or last day shown). The time is "Monday 14 December, 09:00
    to 09:15"; over midnight "Tuesday 15 December, 22:00 to Wednesday 16 December,
    02:00"; all day "Monday 14 December, all day", over days "Monday 14 December to
    Wednesday 16 December, all day". A time in an hour the clock repeats carries its
    offset ("02:30 UTC+2"), and every time ends in " UTC" while the settings have no
    zone. In `Locale.nb`: "mandag 14. desember, 09:00 til 09:15", "hele dagen",
    "foreløpig", "avslått", "avlyst", "skrivebeskyttet", "lagrer", "fortsetter".

So a locked event of 09:00 to 09:15 is "Standup, Monday 14 December, 09:00 to 09:15,
read only" (nb: "Standup, mandag 14. desember, 09:00 til 09:15, skrivebeskyttet").


# View

@docs view


# State

@docs State, init, Msg, update


# Shown days

@docs Span, day, days, workWeek, week, month, showDate, showNext, showPrevious, setSpan, visibleRange


# Focus and scroll

@docs focus, reveal, focusEvent


# Events

@docs Event, event
@docs EventAttribute, resource, detail, tone, category, color, tentative, declined, cancelled, pending, locked, keepInSight, background


# Attributes

@docs Attribute, remote, resources, hours, workingHours, resourceWorkingHours, slotMinutes, maxHeight, onOpen, onOpenDay, menu, onRetry, readOnly, creatable, ariaLabel, settings


# Reading a finished gesture

@docs Change, change, changeEvent, changeWhen, changeResource, When, withdraw

-}

import Html exposing (Html)
import Klar.Color exposing (Color)
import Klar.Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Menu as Menu
import Klar.Remote exposing (Remote)
import Klar.Settings exposing (Settings)
import Klar.Theme exposing (Tone)
import Klar.TimeGrid.Core as Core
import Klar.TimeGrid.MonthView as MonthView
import Klar.TimeGrid.Span as Span
import Klar.TimeGrid.View as View
import Time



-- VIEW


{-| Draws the grid: the day headers, the all-day row, the hours of the shown days in
slots, the events placed by their time (side by side where they overlap), and the now
line. The grid works in every state of the events: while they load, after a failure
(with Try again from `onRetry`) and with old data, the slots stay usable. With the
`month` span it draws the weekday headers and the days of the month's weeks with the
events on them instead, in the same states ("No events this month" when empty).
-}
view : (Msg -> msg) -> List (Attribute id msg) -> State -> Html msg
view toMsg attributes ((Core.State model) as state) =
    let
        config =
            List.foldl (\(Attribute f) c -> f c) Core.defaultConfig attributes
    in
    if Span.isMonth model.span then
        MonthView.view toMsg config state

    else
        View.view toMsg config state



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

A column is as wide as the grid allows, whatever is written in it, so a week on a phone
is hard to read. The span is the application's (it decides what is fetched), so choose it
from the width of the window, at the start and on `Browser.Events.onResize`. Set it only
when the width calls for another span than before (`setSpan` cancels a gesture in progress,
and a resize also comes when only the height changes), and not over a span the user chose:

    spanFor : Int -> TimeGrid.Span
    spanFor windowWidth =
        if windowWidth < 600 then
            TimeGrid.day

        else if windowWidth < 960 then
            TimeGrid.days 3

        else
            TimeGrid.workWeek

    -- model: windowWidth : Int
    --        spanChosen : Bool   -- True once the user picks a span (ShowMonth)
    WindowResized width _ ->
        let
            resized =
                { model | windowWidth = width }
        in
        if model.spanChosen || spanFor width == spanFor model.windowWidth then
            ( resized, Cmd.none )

        else
            let
                grid =
                    TimeGrid.setSpan (spanFor width) model.grid
            in
            ( { resized | grid = grid }
            , if TimeGrid.visibleRange grid /= TimeGrid.visibleRange model.grid then
                fetchBookings (TimeGrid.visibleRange grid)

              else
                Cmd.none
            )

-}
days : Int -> Span
days =
    Span.days


{-| Monday to Friday of the week that holds the shown date. The default. On a
Saturday or Sunday that is the week before, so a weekend today is not on screen.
-}
workWeek : Span
workWeek =
    Span.workWeek


{-| Seven days from the given weekday, holding the shown date.
-}
week : Time.Weekday -> Span
week =
    Span.week


{-| The month that holds the shown date, as whole weeks from the given weekday (four
to six), drawn as a month of days instead of hours: `TimeGrid.month Time.Mon`. The
same events go in: an all-day event, or one that covers more than one day, is a bar
over its days (cut at the end of a week and drawn again in the next, but named once,
with its whole range, on its first piece); an event within one day is a line with its
start time. A week shows three lanes and a row under them, always kept so the weeks
do not change height when the data does, for a "+n more" button on a day with more;
it lists every event of the day, as Enter on the day does. Days outside the month are
muted and today is marked.

People open events here (`onOpen`), and move an all-day event with the keyboard:
Space picks it up, Left and Right move it by a day, Up and Down by a week, Shift+Left
and Shift+Right move its last day (one day is the least), Enter or Space drops it and
Escape puts it back; a move out of the shown weeks shows the month it lands in, as a
move past the edge of the hours does. The drop is the same `Change` as a move of that
event in the hours: `AllDay` with its new dates, and its own resource. A `locked`
event, a `readOnly` grid and an event at a time are not moved (Space opens them), and
nothing is created or moved with the pointer in a month. A month shows the events of
every resource together: `resources`, `resource` (other than in the `Change`),
`hours` and `slotMinutes` are not used, and an event with an unknown resource is
drawn, not warned about. PageUp and PageDown,
`showNext` and `showPrevious` go by a month (Shift+PageUp and Shift+PageDown by a
year); `visibleRange` is the whole weeks shown, so fetch that range. `focusEvent` on
an event hidden behind "+n more" focuses the days instead. With `onOpenDay`,
Shift+Enter on a day opens it, and a click on its number does too.

-}
month : Time.Weekday -> Span
month =
    Span.month


{-| Shows the period that holds a date. Cancels a gesture in progress.
-}
showDate : Date -> State -> State
showDate =
    Core.showDate


{-| Shows the next period, for a "Next" button of the application: the same step as
PageDown (one day for `day`, the number of days for `days`, a week for the weeks, a
month for `month`).
Cancels a gesture in progress. Fetch the events of the new `visibleRange`.
-}
showNext : State -> State
showNext =
    Core.showNext


{-| Shows the previous period, for a "Previous" button: the same step as PageUp.
Cancels a gesture in progress. Fetch the events of the new `visibleRange`.
-}
showPrevious : State -> State
showPrevious =
    Core.showPrevious


{-| Shows another span around the shown date. Cancels a gesture in progress.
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
its top, right under the header, for "open at 08:00": `TimeGrid.reveal 480 grid`.

Send it with the message that opens the page, also when the grid is not drawn yet (its
data is still on its way): it waits up to ten seconds for the grid, and gives up when a
newer `reveal` is sent or the person scrolls the grid first. No timer of your own is
needed. While it waits it goes through `update`, so map the command as any other:

    PageOpened ->
        ( model
        , Cmd.batch
            [ fetchBookings (TimeGrid.visibleRange model.grid)
            , Cmd.map GridMsg (TimeGrid.reveal (8 * 60) model.grid)
            ]
        )

Nothing happens when that hour is not among the `hours`, in a `month`, or without
`maxHeight` (then the grid is as tall as its hours and the body does not scroll; the
page does).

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


{-| An event of the application, made with `event`. The type is opaque: there is no
reader for its id, title or resource. To show only some events (the month view's
"Final only", one room, one person), filter the application's own records first and
only then turn what is left into events:

    model.bookings
        |> List.filter (\b -> not model.finalOnly || b.final)
        |> List.map toEvent

The records keep their id and resource, so a `Change` or a click is matched back to
the record by the id the grid gives.

-}
type alias Event id =
    Core.Event id


{-| An event of the application: its id, title and time. `Timed { start, end }` is
at a time (one of 24 hours or more is drawn in the all-day row); `AllDay { from, to }`
is over whole days, `to` inclusive, drawn in the all-day row. The `When` of a `Change`
goes back in as it is, for a pending draft:
`TimeGrid.event id { title = title, when = TimeGrid.changeWhen c } [ TimeGrid.pending ]`.
-}
event : id -> { title : String, when : When } -> List EventAttribute -> Event id
event id data attributes =
    Core.Event
        { id = id
        , title = data.title
        , when =
            case data.when of
                Timed w ->
                    Core.TimedAt w

                AllDay d ->
                    Core.AllDayOn d
        , extra = extra attributes
        }


extra : List EventAttribute -> Core.Extra
extra attributes =
    List.foldl (\(Core.EventAttribute f) e -> f e) Core.defaultExtra attributes


{-| A setting of one event: its resource, a detail line, its look.
-}
type alias EventAttribute =
    Core.EventAttribute


{-| The resource (room, person, machine) the event belongs to, with the `Ids` of the
resources. It places the event with `resources`: there, an event with no resource
or one that is not among them is not drawn, and the grid shows a warning with how many.

Without `resources` the grid does not use it and says nothing about it: the event is
drawn in its day's column like one without a resource (and a `background` range over
every column), its accessible name names no resource, and no warning is shown. It is
only carried along: a move or a resize of the event (keyboard or pointer, also in a
`month`) keeps it, so `changeResource` of that `Change` gives it back with the same
`Ids`.

-}
resource : Ids r -> r -> EventAttribute
resource ids value =
    Core.EventAttribute (\e -> { e | resource = Just (Ids.toKey ids value) })


{-| A line under the title and the time, such as the organiser. It is drawn when the
event is tall enough for all of it: the title comes first, then the time, then this. It
is always in the event's accessible name.
-}
detail : String -> EventAttribute
detail text =
    Core.EventAttribute (\e -> { e | detail = Just text })


{-| The color of the event, as a tone. The default is the primary look. An event has
one color: the last of `tone`, `category` and `color` wins.
-}
tone : Tone -> EventAttribute
tone value =
    Core.EventAttribute (\e -> { e | tone = Just value, category = Nothing, color = Nothing })


{-| The color of the event, as one of the eight categorical colors of the charts
1 to 8, counted as the slots of `Klar.Chart` count the same palette
(`Chart.withSlot`, `Chart.segmentSlot`, `Chart.pointSlot`): `category 3` is the
color of `Chart.withSlot 3`. A number outside goes round as a slot does: 9 is 1,
0 is 8, -1 is 7. The last of `tone`, `category` and `color` wins. (Not to be confused with the time
slots of the grid, `slotMinutes`.)

This is the color of a calendar (or a project, a team) the application chooses: keep
a category per calendar and give it to every event of that calendar. The colors are
tokens of the theme, so they follow light and dark mode and keep the event's text
readable (a light tint of the color behind the theme's text, the full color on the
event's leading edge); in forced colors every event has the same system colors. A
color is never the only sign: say the calendar in the `detail` line or the title
where it matters. Eight categories, not any color: a ninth calendar shares the
first (9 is 1); a calendar whose color the person chose is `color`.

-}
category : Int -> EventAttribute
category n =
    let
        -- the slot as Chart counts it (Chart.Colors: modBy 8 (slot - 1))
        slot =
            modBy 8 (n - 1) + 1
    in
    Core.EventAttribute (\e -> { e | category = Just slot, tone = Nothing, color = Nothing })


{-| The color of the event as a [Klar.Color](Klar-Color) of your data: the color a
person chose for a calendar (of 24, or any), kept with the calendar and given to
each of its events. The last of `tone`, `category` and `color` wins.

    case Color.hex calendar.color of
        Just c ->
            TimeGrid.color c

        Nothing ->
            -- position counts from 0, the categories from 1
            TimeGrid.category (calendar.position + 1)

The event is filled with the color as it is, the same in light and dark mode (it is
data, not the theme), and its text is black or white, whichever has the higher
contrast on it (WCAG 2): every color reads at 4.5:1 or more. Its edge is the same
color, a little darker. In a `month` it fills the bars and marks the chips; a
`background` range takes it as its tint. `tentative` and `declined` keep their own
look (outlined, no fill) with the color as the outline; `cancelled` and `pending`
are drawn over it. In forced colors every event has the same system colors. A color
is never the only sign: say the calendar in the `detail` line or the title where it
matters.

-}
color : Color -> EventAttribute
color value =
    Core.EventAttribute (\e -> { e | color = Just value, tone = Nothing, category = Nothing })


{-| Not confirmed yet: drawn outlined with a pattern, and said ("tentative").
-}
tentative : EventAttribute
tentative =
    Core.EventAttribute (\e -> { e | tentative = True })


{-| The person whose calendar this is has declined it; it still takes place: drawn
outlined, with no fill and its title struck through, and said ("declined"). For an
event that does not take place at all, use `cancelled`. With `tentative` too, the
declined look wins (it has no fill, so no pattern); both are said.
-}
declined : EventAttribute
declined =
    Core.EventAttribute (\e -> { e | declined = True })


{-| Cancelled, it does not take place: drawn muted and struck through, and said
("cancelled"). For an invitation the person has said no to, use `declined`.
-}
cancelled : EventAttribute
cancelled =
    Core.EventAttribute (\e -> { e | cancelled = True })


{-| A change of the application that is being saved: drawn dashed, and said ("saving").
A time that is only proposed, and is not on its way to the server, is `tentative`.
-}
pending : EventAttribute
pending =
    Core.EventAttribute (\e -> { e | pending = True })


{-| This event cannot be moved or resized (it can still be opened).
-}
locked : EventAttribute
locked =
    Core.EventAttribute (\e -> { e | locked = True })


{-| Draws this event before the others when more overlap than there are columns (see
"Overlapping" at the top): the events without it go behind "+n" first. For the events
that matter most to the person who looks, such as their own among those of other teams.
In the hours only; a `month` lists its days as before. Without it the shorter and later
events of a full group are the ones that go behind "+n".

    TimeGrid.event b.id
        { title = b.title, when = b.when }
        (if b.organiser == me then
            [ TimeGrid.keepInSight ]

         else
            []
        )

-}
keepInSight : EventAttribute
keepInSight =
    Core.EventAttribute (\e -> { e | keepInSight = True })


{-| Not an event but a shaded range behind the events, such as out of office, a
holiday or the busy time of a person in a resource column:

    TimeGrid.event b.id
        { title = "Out of office", when = TimeGrid.AllDay { from = b.from, to = b.to } }
        [ TimeGrid.background, TimeGrid.resource personIds b.person ]

It goes in with the other events of `remote` (so it comes and goes with their data,
and its id is one of theirs), over its time in its column (an `AllDay` range over
the whole of each of its days, cut to the shown `hours`; it shades only the hours,
not the all-day row), behind the events as a light hatched tint (the slots' selection
and focus show through it), with its title written small at its top. Ranges over each
other add their tints; ranges that start within a slot of each other in a column write
their titles once, joined ("Holiday, Out of office"). Its id shares the events' ids: a
background and an event with the same id are two events with one id (the first is
drawn, with a warning). Its `resource`, `tone`, `category` and `color` are used
as for an event; the other event attributes are not. It is not an event: it takes
no focus, opens nothing, is never moved, is not counted, and does not take room
from the events beside it; the slots under it stay usable (an event may be created
there), and `focusEvent` does not reach it. A focused slot it covers (any part of
it) says its title ("Tuesday 15 December, 10:00, Out
of office, no events"). Not drawn in a `month`.

-}
background : EventAttribute
background =
    Core.EventAttribute (\e -> { e | background = True })



-- ATTRIBUTES


{-| A setting of the grid. The last one of a kind wins.
-}
type Attribute id msg
    = Attribute (Core.Config id msg -> Core.Config id msg)


{-| The events: the `Ids` of their ids, the range of dates they were fetched for
(inclusive) and the data. Data for a range that covers `visibleRange` is drawn (the
month for a week is fine); data for a range that does not cover it is drawn as
loading, so last week's events are never drawn on this week. Without it the grid has
no events and says nothing about them.
-}
remote : Ids id -> { from : Date, to : Date } -> Remote (List (Event id)) -> Attribute id msg
remote ids range data =
    Attribute (\c -> { c | events = Just { ids = ids, range = range, remote = data } })


{-| Splits each day into one column per resource, in the order given. Every event
then needs a `resource` of these; the others are not drawn, with a warning. Without
`resources` (or with an empty list) a `resource` on an event is ignored: the event is
drawn in its day like any other, with no warning (see `resource`).

The header has two rows, each day over its resources; with one day (`setSpan`
`TimeGrid.day`) its date stands once, over all of them. The span is a work week until you
set it, so a board of rooms for one day needs that `setSpan`. Columns
keep a readable width, so a day of many resources (twelve at 1024 px) or a week of
five scrolls sideways inside the grid while the hours (at the start of the line: the left, or the right in a
right-to-left page) and the header stay in view; a slot or event that gets the keyboard
focus is scrolled into view, clear of them.

-}
resources : Ids r -> List { id : r, label : String } -> Attribute id msg
resources ids list =
    Attribute (\c -> { c | resources = List.map (\r -> { key = Ids.toKey ids r.id, label = r.label }) list })


{-| The hours shown, whole hours with `0 <= from < to <= 24`. Default 0 to 24; other
values draw 0 to 24 with a visible warning. An event that lies wholly outside these hours
is not left out: it is drawn as a thin line at the top or bottom edge of its column,
which opens it as any event. (`workingHours` takes minutes, not hours.)
-}
hours : { from : Int, to : Int } -> Attribute id msg
hours value =
    Attribute (\c -> { c | hours = value })


{-| The working hours (business hours), in minutes of the day (`8 * 60` is 08:00): the
time outside them is shaded. Each entry names its weekdays and a stretch `from` to `to`
(0 to 1440, as `reveal`, so 08:30 can be said; `hours` takes whole hours). Entries add up, so a lunch break is two entries and a short Saturday a
third:

    TimeGrid.workingHours
        [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = 8 * 60, to = 16 * 60 }
        , { days = [ Time.Sat ], from = 10 * 60, to = 14 * 60 }
        ]

The shading follows the minutes exactly, also inside a slot: with slots of 30 minutes
and 08:15 to 16:15, the first half of the 08:00 slot and the second half of the 16:00
slot are shaded. A focused slot says "outside working hours" when all of it is outside
and "partly outside working hours" when a part is; a weekday in no entry is shaded all
day. A night shift is two entries, one on each day (22:00 to 24:00, 00:00 to 06:00).
These hours are for every resource; `resourceWorkingHours` gives a resource hours of
its own. It only shades: events may still be created, moved and resized there, so an
application that must refuse them checks the `Change` before it applies it. Default
none: nothing is shaded. An entry whose `from` is not before its `to`, or that is
outside 0 to 1440, is left out with a visible warning, and one whose numbers are both 24
or less (hours taken for minutes) is drawn with a warning. Not used in a `month`.

-}
workingHours : List { days : List Time.Weekday, from : Int, to : Int } -> Attribute id msg
workingHours list =
    Attribute (\c -> { c | workingHours = list })


{-| Working hours of their own for some of the `resources`, in minutes of the day
(`6 * 60` is 06:00), with the `Ids` of the resources: each listed resource uses its own entries (of the same form as
`workingHours`) instead of `workingHours`, on every day shown; the others keep
`workingHours`. A resource listed with no entry for a weekday is shaded all that day,
so `[]` is off all week (a person on leave):

    TimeGrid.resourceWorkingHours dockIds
        [ { id = Dock4, workingHours = [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = 6 * 60, to = 14 * 60 } ] }
        , { id = Dock5, workingHours = [] }
        ]

Default none. Only used with `resources`, and not in a `month`. Each of these draws a
visible warning: an id that is not among the `resources` (its hours are not used), an
id listed twice (the first is used), an entry outside 0 to 1440 (left out), and one whose
numbers are both 24 or less (hours taken for minutes).

-}
resourceWorkingHours : Ids r -> List { id : r, workingHours : List { days : List Time.Weekday, from : Int, to : Int } } -> Attribute id msg
resourceWorkingHours ids list =
    Attribute (\c -> { c | resourceWorkingHours = List.map (\r -> { key = Ids.toKey ids r.id, workingHours = r.workingHours }) list })


{-| The length of a slot in minutes: 5, 10, 15, 20, 30 or 60. Default 30; any other
value draws 30 with a visible warning.
-}
slotMinutes : Int -> Attribute id msg
slotMinutes value =
    Attribute (\c -> { c | slotMinutes = value })


{-| The height in pixels inside which the hours scroll. By default the grid is as tall
as its hours and the page scrolls; `reveal` needs a `maxHeight` to scroll.
-}
maxHeight : Int -> Attribute id msg
maxHeight value =
    Attribute (\c -> { c | maxHeight = Just value })


{-| Opens an event: a click on it, Enter, or a pick in the list of a "+n" button (in a
`month`, also in the list of a day). Receives the event's id.

After a pick in a "+n" list, the list closes and the item that had focus is gone,
so move the focus to what you open: a [Klar.Modal](Klar-Modal) or a
[Klar.Drawer](Klar-Drawer) does it by itself; a side panel or a page in place needs
`Klar.focus "booking-panel" NoOp` from your `update`, or the focus falls to the page.

-}
onOpen : (id -> msg) -> Attribute id msg
onOpen toMsg =
    Attribute (\c -> { c | onOpen = Just toMsg })


{-| Opens a day: the application shows it, usually in its own `day` span. Receives
the date. Default none, and then the day headers and the day numbers are plain text.

    -- view
    TimeGrid.onOpenDay OpenDay

    -- update
    OpenDay date ->
        let
            grid =
                model.grid |> TimeGrid.setSpan TimeGrid.day |> TimeGrid.showDate date
        in
        ( { model | grid = grid }
        , Cmd.batch [ fetchBookings (TimeGrid.visibleRange grid), Cmd.map GridMsg (TimeGrid.focus grid) ]
        )

With it, the day headers of the hours (the day row over the resources of a split
header) and the day numbers of a `month` are buttons. A button's name starts with
the text it shows, then "Open" and the whole day, so speech input can say what it
sees: "Mo 14, Open Monday 14 December" on a header, "14, Open Monday 14 December" on
a day number ("ma 14, Åpne mandag 14. desember" in `Locale.nb`). A click on one opens
its day (in a `month` the clicked day also takes the Tab stop of the days, and Enter
or Space on the focused number presses it). They are not Tab stops, so the Tab stops of the grid stay as they
are: from the keyboard, Shift+Enter opens the day of the focused time slot (when no
new event is being made) or the focused day of a month, said in the help line and
in the cell's `aria-keyshortcuts`. A header keeps its name for the cells under it
(the day, and the resource with `resources`).

-}
onOpenDay : (Date -> msg) -> Attribute id msg
onOpenDay toMsg =
    Attribute (\c -> { c | onOpenDay = Just toMsg })


{-| An actions menu on each event, keyed by your own id: a
[Klar.Menu](Klar-Menu) of your items, such as Duplicate, Change calendar and Delete
(the same idea as `Table.rowActions` and `CommentThread.menu`). No menu by default.

    TimeGrid.menu
        (\id ->
            [ Menu.item "Duplicate" (Duplicate id) |> Menu.withIcon Icon.copy
            , Menu.separator
            , Menu.item "Delete" (AskDelete id) |> Menu.danger |> Menu.withIcon Icon.trash
            ]
        )

It opens under the event with the context menu key or Shift+F10 on a focused event
(said in the help line and `aria-keyshortcuts`), and with a right click (a right
click with Shift held keeps the browser's menu). Its keyboard is the menu's own:
arrows, Enter or Space to pick, Escape or Tab to close, and the focus goes back to
the event. Its name is "Actions for" and the event's title. The grid keeps the
menu's state (one open at a time), so it needs no wiring beyond `update`.

An event whose list is empty has no menu, and nor has an event while one is held
(a keyboard move or a drag). A refresh that takes away an event whose menu is open
leaves the menu open, with its items, until it is closed. A finger has no way to it: a long press picks an event
up. So a menu is never the only way to an action: put the same actions where
`onOpen` leads (the event's dialog or panel). Works the same in a `month`. An item
that opens a dialog opens it without an opener (`""`, as a `Klar.Modal` or
`Klar.ConfirmDialog` takes it), and when the dialog closes the application puts the
focus back on the event with `focusEvent`:

    DeleteCancelled ->
        ( { model | deleting = Nothing }
        , Cmd.map GridMsg (TimeGrid.focusEvent bookingIds booking.id model.grid)
        )

If the event has gone (it was deleted), `focusEvent` lands on the grid instead (in a
`month`, on the days).

-}
menu : (id -> List (Menu.Item msg)) -> Attribute id msg
menu itemsOf =
    Attribute (\c -> { c | menu = Just itemsOf })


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


{-| Whether empty time slots can be clicked, dragged or activated with Enter/Space to
create a new event. Default `True`. Setting `readOnly True` disables both creating and
moving.
-}
creatable : Bool -> Attribute id msg
creatable value =
    Attribute (\c -> { c | creatable = value })


{-| The accessible name of the slot grid, such as "Room bookings". Never shown.
Default "Schedule" (in the language of the settings).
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

When the change opens a dialog or drawer (the details of a new event), give `""` as its
opener: focus goes back to the slot the event was made in, where the arrow keys go on.
With the id of the grid it would go to the grid's root, where they do nothing.

    Just c ->
        let
            ( dialog, cmd ) =
                Modal.open "" model.newBooking
        in
        ( { model | grid = grid, draft = Just c, newBooking = dialog }
        , Cmd.batch [ gridCmd, Cmd.map NewBookingMsg cmd ]
        )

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


{-| The resource of the new time, read with the `Ids` of the resources (pass the same
`Ids` the `resources` and `resource` were made with; a key these `Ids` do not know
gives `Nothing`). With `resources`: the resource of the column it was dropped or made
in. Without `resources`: a new event has none (`Nothing`), and a moved or resized
event keeps the `resource` it was given, unchanged (`Nothing` when it had none).
-}
changeResource : Ids r -> Change id -> Maybe r
changeResource ids (Change c) =
    Maybe.andThen (Ids.fromKey ids) c.resource


{-| Takes back what a screen reader heard about the last gesture. The grid says "Moved to
Tuesday 15 December, 12:00 to 12:45." as an event is dropped, before you have saved it.
When the change comes to nothing (a rule of yours refuses it, the person cancels your
dialog, the server says no), call this in the same update and the grid says "Move
cancelled." ("New event cancelled." for a new event):

    MoveRefused ->
        ( { model | draft = Nothing, grid = TimeGrid.withdraw model.grid }, Cmd.none )

The events are yours, so it moves nothing, and focus and the shown days stay. After any
other step it changes nothing. [`Kanban.withdraw`](Klar-Kanban#withdraw) and
[`Sortable.withdraw`](Klar-Sortable#withdraw) are the same for a board and a list.

-}
withdraw : State -> State
withdraw =
    Core.withdraw
