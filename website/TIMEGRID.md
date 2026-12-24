# Klar.TimeGrid: design

Status: built and exposed as `Klar.TimeGrid` (December 2026, with day, week, work-week and month spans, resource columns, working hours, an event menu, event colours, declined events and background ranges). The slices below are built: pure wall-clock core, keyboard and pointer create, move and resize,
resource columns, remote states and the shown range, and the module is in `exposed-modules`. The module documentation is the
current contract; this file keeps the design reasons and the decisions behind it. Read
it as design history where it speaks of what is "planned" or "later". Cut from 1.0:
uneven slots (a lunch gap) and more than ten resources (see [ROADMAP.md](../ROADMAP.md)). Like
[GRID.md](GRID.md), it was written before any code, as AGENTS.md asks.

## What it is for

A day, work-week or week of hours with events placed by their time, optionally split
into resources (rooms, people, machines) as columns: the scheduling surface of a
booking, staffing or meeting application. The user sees what is booked, opens an event,
and creates, moves or resizes one with the pointer or the keyboard. The grid never owns
the events: they stay the application's records, and the grid keeps only what the user
is doing right now (the focus, a gesture in progress). A finished gesture is a `Change`
that the application reads by comparing the state before and after `update`, applies
(usually as a pending draft) and saves.

Why Klar needs it: the calendar application keeps its own `apps/calendar/src/Grid.elm`
(inline styles, hard-coded English, no keyboard model beyond Tab through every event,
24 slot buttons per day, overlap layout in the app's `Occurrence.layoutDay`), and its
FINDINGS.md lists "a public scheduling grid with typed event/resource identities,
keyboard movement, overlaps, selection and bounded visible ranges" as a library gap.

`Klar.Calendar` stays the month calendar for choosing a day or a period, with marks on
days. `Klar.Recurrence` stays the arithmetic of repeating dates. `Klar.Timeline` stays
a vertical list of things that happened. One way for each job.

## Not in the grid (non-goals)

- **Recurrence expansion.** The application expands its series for the visible range
  (`Klar.Recurrence.between` over `visibleRange`) and gives each occurrence an id of its
  own (`OccurrenceId seriesId date`). "This event or the whole series?" after a move is
  the application's question (`Klar.ConfirmDialog`), not the grid's.
- An agenda view (a list), a
  horizontal timeline / Gantt of resources (Bryntum Scheduler, Syncfusion Timeline):
  a different component if ever.
- A time zone database. The grid uses the zone of `Settings` as given (see "Time zone").
  A second time zone in the gutter is later.
- Free/busy, capacity, conflict rules, working-hour policy, availability search. The
  application may refuse a `Change`; the grid never decides that an overlap is wrong.
- Rich Html inside events (nested interactive content breaks the keyboard model and the
  drag layer). Events show a title, an optional detail line and the time.
- Copy/paste and duplicate of events, multi-select of events, printing, iCalendar import.
- Virtualisation of many resources; S-slices cap the drawn cell count instead (Risks).

## Comparison with the best in class

From product documentation and use as known in mid 2026; details may differ by version.

| | FullCalendar timeGrid | MUI X Scheduler | Syncfusion Schedule | Bryntum Calendar | Google Calendar | Klar.TimeGrid (this design) |
|---|---|---|---|---|---|---|
| Views | day, week, custom N days | day, week, month, agenda | day, week, work week, month, timeline | day, week, month, resource day | day, week, 4 days, custom | day, work week, week, N days |
| Bounded hours | `slotMinTime/slotMaxTime` | yes | `startHour/endHour` | yes | no (scroll 24 h) | `hours { from, to }` |
| Slot size | `slotDuration` | yes | `timeScale` interval + slot count | yes | 15 min fixed | `slotMinutes` (divisor of 60) |
| Overlaps | columns, or cascading (`slotEventOverlap`) | columns | columns | columns / stack | cascading columns | columns per cluster, expanded right, no cascade |
| Resources as columns | premium plugin | yes | grouping | yes | no | day-major sub-columns |
| Time zone / DST | named zones via plugins | adapter | `timezone` property | yes | per-calendar zones | `Settings` zone (eras via `Time.customZone`) |
| Keyboard | weak (events tabbable) | partial | arrow keys over cells, shortcuts | rich | shortcuts (c, j/k, d/w) | WAI-ARIA grid + keyboard move/resize with announcements |
| Drag create/move/resize | yes, long-press on touch | yes | yes | yes | yes | yes, pointer events, long-press on touch |
| State owner | library (mutable) | library/React | library | library store | app | application; grid holds only the gesture |

What we take: bounded hours and slot size (FullCalendar, Syncfusion), columns per
overlap cluster expanding into free columns (FullCalendar default), resources under days
(FullCalendar resource timeGrid), long-press drag on touch (FullCalendar), all-day row
with "+n more" (Google), now line (all). What we do better: the whole surface works with
the keyboard and a screen reader, including move and resize (WCAG 2.1.1 and 2.5.7), and
events never jump: a gesture is a proposal the application accepts.

## Decisions

1. **The application owns the events; the grid owns only the gesture.** `State` holds the
   DOM id, the shown date and span, the keyboard focus, and the gesture in progress
   (create selection, keyboard grab, pointer drag) as keys and slot numbers, never
   functions or records of the application (AGENTS.md). A finished gesture is read with
   `TimeGrid.change ids before after : Maybe (Change id)` exactly like
   `Kanban.move`. If the application does nothing, the event springs back (like
   `Sortable`). Reason: the save, the conflict policy and the undo are the application's;
   an optimistic "pending" draft is one option on its own event (`pending`), drawn dashed
   with a hidden "Saving" text. Pending drafts are app-held: the grid never invents an event.
2. **Typed ids through `Klar.Ids`.** Events carry the application's own id type (`Ids id`
   given once with `remote`); resources their own (`resources : Ids r -> List { id : r,
   label : String }`). `State` and `Msg` hold the keys as text. A `Change` gives the event
   id back typed (`Nothing` for a new event) and the resource through
   `changeResource : Ids r -> Change id -> Maybe r`, so an app without resources never
   writes a resource type.
3. **Moments in, moments out; layout in wall time of the `Settings` zone.** A timed event
   is `start`/`end : Time.Posix`; an all-day event is `from`/`to : Date` (inclusive). The
   grid converts to wall minutes with `Settings.zone`, lays out, and converts a slot back
   to a moment. Rows are always wall-clock time (00:00 to 24:00, or the bounded hours).
   - Spring forward: the skipped wall hour is drawn hatched with a hidden "does not exist"
     text, is not focusable for create, and a move or drop into it snaps forward to the
     first wall time that exists (the RFC 5545 rule; the same rule as `Date.toPosix`).
   - Fall back: the repeated hour is drawn once; events from both passes fall into the
     same rows and the overlap layout puts them side by side; their spoken and visible
     times carry the offset (`01:30 UTC+2`, `01:30 UTC+1`). A slot in that hour resolves to
     the first pass. An event across the change is drawn by its wall times (a 3-hour
     event can be drawn 2 hours tall); its text says the true times.
   - The zone is only as good as the application gives it: `Time.here` has no DST rules,
     so the module doc repeats the `Settings.withZone` advice (`Time.customZone` with the
     eras from the page flags). Until a zone is given, times are written with "UTC" (as
     `Settings.time` does), so a missing zone is seen at once.
4. **Span and navigation in `State`, like `Klar.Calendar`.** `showDate`, `setSpan`,
   `visibleRange`, PageUp/PageDown change period inside the grid, and the application
   compares `visibleRange` before and after `update` to fetch (the Calendar module-doc
   recipe). Spans are an opaque `Span` (`day`, `days n`, `workWeek`, `week firstWeekday`)
   so more can be added without a major release. `workWeek` is Monday to Friday; `week`
   takes the first weekday because `visibleRange` must not depend on the view's settings.
5. **Remote per range.** `remote : Ids id -> { from : Date, to : Date } -> Remote (List (Event id)) -> Attribute`
   (the `Ids` and the data in one attribute, as `Transfer.remote`).
   Data whose range does not cover the visible range is treated as loading, so last week's
   events are never drawn on this week; a wider range (the month for a week) is drawn. The grid itself (slots, headers, create) works in every
   state; only the event layer changes: loading (polite "Loading events", `aria-busy`),
   failed (an inline error bar with Try again from `onRetry`, inside `Freshness.region`
   with the root id so `Klar.focus` lands), empty (a quiet "No events in this period" line,
   slots still usable), data, refreshing and old (`Freshness.wrap` around the event layer,
   the same elements in every state so a focused event keeps focus).
6. **Overlap layout: columns per cluster, expanded.** Timed events of one day column are
   sorted by (start, longer first, key); a cluster is a run of transitively overlapping
   events; each event gets the first free column; then it widens right over columns that are
   free for its whole time (FullCalendar's default). No cascading offsets: they hide text
   and make widths unpredictable for the keyboard order. An event shorter than one slot is
   drawn one slot tall. When a cluster needs more columns than fit at the minimum event
   width (`--klar-timegrid-event-min-w`), the last visible column shows "+n" which opens a
   `Klar.Popover` list of the hidden events (S7). Pure function in `TimeGrid/Layout.elm`,
   tested on its own (the app's `Occurrence.layoutDay` is the reference behaviour).
7. **All-day row.** All-day events and timed events of 24 hours or more go in a row above
   the hours, as bars over the days they cover, in lanes (first fit). More than 3 lanes:
   "+n more" expands the row (a flag in `State`). A timed event that crosses midnight and is
   shorter than 24 hours is drawn in both day columns, cut, with a "continues" mark on each
   cut edge; it is one event for the keyboard (focus goes to its first piece).
8. **Bounded hours and slot size.** `hours { from = 7, to = 19 }` (whole hours, 0 to 24)
   draws only those rows; an event partly outside is cut at the edge with "starts 06:30" /
   "ends 20:00" in its text; an event wholly outside is drawn as a small mark at the edge
   that opens it. `slotMinutes` takes 5, 10, 15, 20, 30 or 60; any other value draws 30 and
   a visible developer warning (bad configuration is shown, never guessed silently, as
   Kanban does). Defaults: 0 to 24, 30 minutes. `reveal minutes state : Cmd Msg` scrolls the
   body (`Browser.Dom.setViewportOf`) to a time, for "open at 08:00", right under the sticky
   header. It may be sent before the grid is drawn: it goes through `update` ten times a
   second for up to ten seconds until the hour is on the page, and gives way to a newer
   `reveal` and to a scroll of the body (`Core.updateReveal`).
9. **Keyboard: two tab stops, both roving.** DOM order is the event layer, then the slot grid.
   - *Events* (a `role=group` per day column with buttons; one tab stop for all events):
     Up/Down previous/next event in the same column by start, Left/Right the event nearest
     in time in the previous/next column, Home/End first/last event of the view. Enter
     opens (`onOpen id`). Space grabs the event (unless `readOnly`): then Up/Down move it by
     one slot, Left/Right by one column (day, or resource), Shift+Up/Shift+Down change its end
     by one slot (never below one slot), Enter or Space drops (a `Change`), Escape cancels
     and puts it back, Tab cancels too. Each step is announced in the grid's live region:
     "Planning, Tuesday 10:30 to 11:30, moved from 10:00. Enter to drop, Escape to cancel."
   - *Slots* (`role=grid`, rows are slot times, columns are days or day x resource; one tab
     stop): arrows move by slot and column, Home/End first/last slot of the shown hours,
     Ctrl+Home/Ctrl+End first/last cell, PageUp/PageDown previous/next period, `t` today.
     Enter or Space starts a new-event selection of one slot; Shift+Up/Down extend it;
     Enter confirms (a `Change` with no event id), Escape cancels. The focused cell says its
     day, time and how many events cover it ("Tuesday 15 December, 10:00, 2 events").
   Reason: WAI-ARIA grid cells cannot hold events that span rows, and the ARIA
   "interactive content in a cell" pattern (Enter into a cell, Escape out) would make
   opening an event a two-step act. Two roving tab stops keep Tab cheap (as Calendar and
   DataGrid: one stop per surface) and each key means one thing. After a drop, `update`
   returns the command that keeps focus on the moved event (`Kanban.focusCard` pattern);
   events are keyed so focus survives the application's re-render.
10. **Pointer: one layer, no subscription, snapped.** The `Sortable` technique: a press
    that moves 4 px starts a drag; a transparent layer over the window receives
    pointermove/pointerup while it lasts (one cursor, no text selection), Escape cancels,
    a mouse released outside the window cancels when it comes back. Press on empty slots and
    drag: create (within one column). Press an event body: move (across columns, snapped to
    slots). Press the bottom edge handle: resize the end. A preview is drawn where it would
    land, with the time in it; the original stays dimmed. Positions come from decoders
    (`offsetY` at press, then `clientY`/`clientX` deltas over `offsetHeight`/`offsetWidth`
    of the column decoded at press), so no JavaScript. Touch and pen: long-press
    (500 ms, with a `Process.sleep` counter) starts a drag, so a swipe scrolls; a tap on a
    slot does nothing (no accidental creates), a tap on an event opens it. One delegated
    handler on the grid root reads `data-` attributes of the target, not a handler per cell.
11. **Now line and today.** From `Settings.now` and `Settings.today`: a line in today's column
    when now is inside the shown hours (`aria-hidden`, a label in the gutter), today's header
    with `aria-current="date"`. The application refreshes `now` with `Time.every 60000`
    (already the Settings recipe). No clock read by the library.
12. **Look on tokens; colour is never the only sign.** Event colour is a `Theme.Tone` or a
    categorical slot (`category 1..8`, the chart palette slots), never a hex value. Tentative
    (`tentative`) is outlined with a pattern, declined (`declined`: still takes place) is
    outlined with no fill and its title struck through, cancelled (`cancelled`) is muted and struck through,
    `pending` is dashed with "Saving", `readOnly` has no resize handle and says "read only".
    Density from `Settings`: the slot height is a token (`--klar-timegrid-slot-h`, smaller in
    compact, larger in comfortable). Forced colors: events get a `CanvasText` border, the focused
    event and cell a `Highlight` outline, the now line `Highlight`, the skipped hour `GrayText`
    hatching, the drop preview a dashed `Highlight` border, the sticky header, corner and hours
    a `Canvas` background (opaque over what scrolls under them).
13. **Both locales.** Every built-in text (All day, New event, +n more, Loading events,
    No events in this period, the announcements, "continues", "does not exist", Saving, the
    help line) is `Locale.pick { en, nb }`. Weekday and date texts through `Klar.Format`;
    times on the 24-hour clock as `Settings.time`. Never a `case` on a locale.

## Accessibility

- Slot grid: `role=grid`, `aria-label` (from `ariaLabel`, required), `aria-rowcount`,
  `aria-colcount`, `aria-describedby` to the always-drawn help line; header row of
  `columnheader`s (day, and resource), each later row a `row` with a `rowheader` (the time,
  `aria-hidden` visually small) and `gridcell`s with `aria-selected` during a create selection.
  Skipped-hour cells `aria-disabled=true`.
- Events: buttons with a full spoken label: title, day, time range (with offset in a DST
  overlap), resource, detail, state words (tentative, read only, saving, continues). While
  grabbed, the state is announced (no `aria-pressed`, which would make it a toggle button)
  and `aria-describedby` points at the help ("Arrow keys move, Shift+arrows change the end").
- One always-drawn polite live region (`role=status`) per grid for gestures and Remote
  changes; no announcement per re-render.
- Target size: the resize handle is at least 24 px tall on touch (`pointer: coarse`), and
  WCAG 2.5.7 is met by the keyboard path and by `onOpen` (the app's dialog can edit times).

## API sketch

```elm
-- state
TimeGrid.init : String -> State                      -- the DOM id; shows today once showDate is called
TimeGrid.update : Msg -> State -> ( State, Cmd Msg )
TimeGrid.view : (Msg -> msg) -> List (Attribute id msg) -> State -> Html msg

TimeGrid.showDate : Date -> State -> State           -- usually Settings.today at init
TimeGrid.showNext, TimeGrid.showPrevious : State -> State  -- the step of PageDown/PageUp
TimeGrid.setSpan : Span -> State -> State
TimeGrid.day, TimeGrid.workWeek : Span
TimeGrid.days : Int -> Span                          -- 1..14
TimeGrid.week : Time.Weekday -> Span
TimeGrid.visibleRange : State -> { from : Date, to : Date }
TimeGrid.focus : State -> Cmd Msg                    -- the last focused event or cell
TimeGrid.reveal : Int -> State -> Cmd Msg            -- scroll to a minute of the day
TimeGrid.focusEvent : Ids id -> id -> State -> Cmd Msg

-- events
TimeGrid.event : id -> { title : String, when : When } -> List EventAttribute -> Event id
TimeGrid.resource : Ids r -> r -> EventAttribute
TimeGrid.detail : String -> EventAttribute
TimeGrid.tone : Tone -> EventAttribute
TimeGrid.category : Int -> EventAttribute
TimeGrid.tentative, TimeGrid.declined, TimeGrid.cancelled, TimeGrid.pending, TimeGrid.locked : EventAttribute
TimeGrid.background : EventAttribute                -- a shaded range behind the events, not an event

-- attributes
TimeGrid.remote : Ids id -> { from : Date, to : Date } -> Remote (List (Event id)) -> Attribute id msg
TimeGrid.resources : Ids r -> List { id : r, label : String } -> Attribute id msg
TimeGrid.hours : { from : Int, to : Int } -> Attribute id msg
TimeGrid.slotMinutes : Int -> Attribute id msg
TimeGrid.maxHeight : Int -> Attribute id msg         -- the body scrolls inside this height
TimeGrid.onOpen : (id -> msg) -> Attribute id msg
TimeGrid.onRetry : msg -> Attribute id msg
TimeGrid.readOnly : Bool -> Attribute id msg         -- no create, move or resize at all
TimeGrid.ariaLabel : String -> Attribute id msg
TimeGrid.settings : Settings -> Attribute id msg

-- reading a finished gesture
TimeGrid.change : Ids id -> State -> State -> Maybe (Change id)
TimeGrid.changeEvent : Change id -> Maybe id         -- Nothing: a new event
TimeGrid.changeWhen : Change id -> When
TimeGrid.changeResource : Ids r -> Change id -> Maybe r
type When = Timed { start : Time.Posix, end : Time.Posix } | AllDay { from : Date, to : Date }
```

`resource` erases the resource type to its key (so the list type does not need it). One
constructor takes `When`, so the `When` of a `Change` goes back in as a pending draft
with no `case`. `update` needs no events: messages carry keys, slot
numbers and the neighbour key computed by the handlers in `view` (the DataGrid / Table rule).
`When` is an exposed closed union (two shapes of time, which will not grow). Names are
provisional; `Change` mirrors DataGrid's word and `Kanban.move`'s reading pattern.

Wiring (the module doc example of `Klar.TimeGrid` is the full version, with the save,
`focusEvent` after it, `Klar.focus` after Try again and `showNext`):

```elm
-- model: grid : TimeGrid.State, bookings : { range : { from : Date, to : Date }, data : Remote (List Booking) }
GridMsg m ->
    let
        ( grid, cmd ) = TimeGrid.update m model.grid
    in
    case TimeGrid.change bookingIds model.grid grid of
        Just c -> ( { model | grid = grid, saving = Just c }, Cmd.batch [ Cmd.map GridMsg cmd, saveBooking (TimeGrid.changeEvent c) (TimeGrid.changeWhen c) (TimeGrid.changeResource roomIds c) ] )
        Nothing -> ( { model | grid = grid }, Cmd.map GridMsg cmd ) -- and fetch when visibleRange changed

TimeGrid.view GridMsg
    [ TimeGrid.ariaLabel "Room bookings"
    , TimeGrid.settings model.settings
    , TimeGrid.remote bookingIds model.bookings.range (Remote.map (List.map toEvent) model.bookings.data)
    , TimeGrid.hours { from = 7, to = 19 }
    , TimeGrid.slotMinutes 15
    , TimeGrid.onOpen OpenBooking
    , TimeGrid.onRetry RetryBookings
    ]
    model.grid
```

## Slices

Each slice is one lane of about 60 to 90 minutes. S2 fixes every `Msg` variant and `State`
field (stubs that do nothing) so S3, S4 and S5 only fill in their own internal modules and
can run side by side. The module stayed out of `exposed-modules` until S8 (tests import it
from `src` directly); the website can only use exposed modules, so its section came last.

- **S1 Pure core.** `TimeGrid/Wall.elm` (moment <-> wall minute in a `Time.Zone`, skipped and
  repeated wall hours of a date, slot -> moment with the forward/first-pass rules),
  `TimeGrid/Layout.elm` (clusters, columns, expansion, cut at bounded hours and midnight,
  all-day lanes), `TimeGrid/Span.elm` (span -> days, `visibleRange`, next/previous period).
  Done: tests with a `customZone` Oslo for both DST days 2026 (29 March, 25 October),
  cluster cases (chain, nested, identical, zero length, 3-deep expand), lanes, `days 14` and
  `week Sun` ranges; no public module yet.
- **S2 Public skeleton and static view.** `src/Klar/TimeGrid.elm` (types, `init`, `update`
  stub, all attributes, `view`), `TimeGrid/Core.elm` (State, all Msg variants), `TimeGrid/View.elm`,
  CSS `src/Klar/Internal/Css/TimeGrid.elm` registered in `Css.elm` (tokens, density, forced
  colors). Draws headers, gutter, slot grid markup, events placed by Layout, all-day row, now
  line, hatched skipped hour, both locales. Done: markup tests (roles, counts, rowheaders,
  `aria-current`, event labels with offset in the repeated hour, nb texts), `check:rules`
  clean, Remote `Loaded` only.
- **S3 Slot keyboard and create.** `TimeGrid/Slots.elm` (roving over cells via
  `Internal.Roving`, keys, selection), Core update branches for slots, `change` for create.
  Done: key-table tests (arrows, Home/End, Ctrl+Home/End, PageUp/Down change `visibleRange`,
  `t`), create by Enter + Shift+Down x3 gives a 4-slot `Timed` change in the zone, Escape
  gives none, skipped hour not selectable, announcements en/nb.
- **S4 Event keyboard: open, move, resize.** `TimeGrid/Grab.elm` (event roving, grab
  machine), Core branches, `focusEvent`, `changeEvent`/`changeWhen`/`changeResource`.
  Done: tests for navigation order across columns, Enter -> `onOpen id`, grab + Down x2 +
  Right + Enter -> moved change, Shift+Up never below one slot, Escape and Tab cancel with
  no change, `readOnly` events cannot be grabbed, drop into skipped hour snaps forward,
  announcement texts, focus command after drop.
- **S5 Pointer create, move, resize.** `TimeGrid/Drag.elm` (pure machine like
  `Sortable/Machine.elm`: press, threshold, long-press timer counter, snap, drop, cancel),
  view hooks (delegated handler, layer, preview). Done: machine tests (4 px threshold, snap
  rounding, cross-column move, resize clamp, Escape, release outside), markup of the layer
  and preview; a headless-Chrome check (CDP recipe) of a mouse drag and a touch long-press on a
  local test page.
- **S6 Remote states and range.** View and Core for `events` with a range,
  `Freshness.wrap`/`region`, error bar, empty line, live text. Done: tests for each of the six
  states, wrong-range data drawn as loading, Try again sends `onRetry`, the root id in every
  state, `check:rules` clean (no `Freshness.Fresh` branch).
- **S7 Resources, overflow, polish.** Day-major resource columns (headers in two rows,
  `aria-colcount`), "+n" overflow popover, all-day "+n more" toggle, cut markers outside
  bounded hours, `pending`/`tentative`/`cancelled`/`readOnly` looks, `maxHeight`, `reveal`,
  horizontal scroll with sticky gutter past a minimum column width. Done: tests for resource
  moves (Left/Right step through day x resource), overflow counts, cut texts, look classes.
- **S8 Expose, document, show.** `exposed-modules`, module doc (Use when / Do not use when /
  Quick path / the wiring above), every name documented, website section (DateTime gallery
  page or a new Scheduling page in `Catalog.elm`) with a room-booking demo of 5 rooms, gallery
  options regenerated, `npm run gen:ai-docs`, `npm run check`, browser QA at 1024 px with mouse,
  keyboard, a screen-reader text pass and forced colors, no console errors.
- **Later (not T407):** move `apps/calendar` from its own `Grid.week` to `Klar.TimeGrid`
  (an app task, T602-like), a second time zone in the gutter, top-edge resize, multi-day
  create in the all-day row, virtualised resources.

## Risks

- **Size of the slot grid.** A week at 15 minutes is 672 cells; 10 resources make 6 720.
  Mitigation: lean cells (no per-cell handlers, one delegated handler), `hours` bounds,
  a documented cap (drawn cells above ~3 000 is a developer warning); virtualisation later.
- **DST with a fixed-offset zone.** `Time.here` gives no eras, so DST days are wrong in
  apps that do not follow the `customZone` advice. Mitigation: the doc says it in the first
  screen; S1 tests prove the behaviour with eras; the UTC label when no zone is given.
- **Pointer geometry without JavaScript.** Decoded `offsetY`/`clientY` and column widths can
  drift if the body scrolls during a drag (wheel) and there is no auto-scroll at the edges.
  Mitigation: decode the scroller's `scrollTop` on each move through the layer target's
  known id path, or cancel the drag on scroll; v1 has no edge auto-scroll (as `Sortable`).
  Spike this first in S5.
- **Two tab stops** may surprise people who expect one; the help line and the grid label say
  it. Revisit after a screen-reader pass in S8.
- **API surface.** About 40 names. The Option/Attribute split and `Change` reading must be
  reviewed against rule 8 at the end of S2 before S3-S5 build on them.
- **Parallel lanes on Core.** If S2 misses a Msg variant, S3-S5 collide in `Core.elm`.
  Mitigation: S2's done criteria include the full Msg list from this document.

## S1 notes

Built December 2026: `src/Klar/TimeGrid/Wall.elm`, `Layout.elm`, `Span.elm` (internal; only `Klar.TimeGrid` is exposed) and
`tests/TimeGridCoreTest.elm`. Where the code differs from or sharpens the design above:

- **Skipped hour: the end of the gap, not RFC 5545.** Decision 3 says a time in the skipped
  hour "snaps forward to the first wall time that exists (the RFC 5545 rule; the same rule as
  `Date.toPosix`)". Those are two different rules: RFC 5545 moves the time by the length of
  the gap (02:30 becomes 03:30, which `DateTimePicker.toPosix` does), `Date.toPosix` takes the
  first time that exists (03:00). `Wall.toMoment` takes the first time that exists, because a
  grid row inside the gap has no meaning of its own; S3/S4 keep an event's true duration
  from there. `DateTimePicker` is unchanged.
- **Backwards on the wall.** An event from 02:45 UTC+2 to 02:15 UTC+1 (30 real minutes)
  ends before it starts in wall time. `Layout` takes such an end as the start, so it is drawn
  one slot tall at its start; its text (S2) says the true times.
- **A whole day on a change day is not "long".** Midnight to midnight is 23 hours on
  29 March and 25 on 25 October; `Wall.isLong` counts true time, so the first stays in the
  timed grid (drawn 00:00 to 24:00) and the second goes to the all-day row. Applications that
  mean "all day" should use an `AllDay` time, which has no such edge.
- **Marks at the edges are not laid out** against the events of the column (they have no
  height); an event that ends exactly at the first shown hour is a mark, a zero-length event
  exactly at it is inside.
- **A minimum-height piece at the bottom edge** moves up to stay one slot tall inside the
  shown hours rather than draw past them.
- `Span.days n` starts at the shown date; `workWeek` is Monday to Friday of the week that
  holds it (a Saturday shows the week before it); `next`/`previous` move `days n` by n days and
  the weeks by 7.

## S3-S6 notes

- **Scrolling during a drag.** Pointer positions are kept in the body's content
  coordinates: the body's `scrollTop`/`scrollLeft` are decoded at the press and on each
  move (and on the body's own `scroll`), so a wheel scroll during a drag does not make the
  preview drift. There is no auto-scroll at the edges in v1 (as `Sortable`); the
  application can make the body tall enough or the person scrolls with the wheel.
- **Keyboard only in v1.** All-day bars, the continued pieces of an event across midnight
  (the parts after the first) and the edge marks of events wholly outside the shown hours
  are not taken by the pointer: a click on a bar or a mark opens the event, a continued
  piece (drawn for the eye, `aria-hidden`) does nothing. They are moved with the keyboard (Space, arrows, Enter) or the application's own dialog.
- **Long-press on a slot** (touch and pen) creates a one-slot event when the finger is
  lifted without moving; moving after the long-press stretches it as a mouse drag does.
- **"Moved to"** is the announcement after a drop of a move and also after a resize (the
  text says the new time range, which covers both).

## S7 notes

- **"+n" past the overlap columns.** Elm cannot measure a column, so the minimum event
  width stands as a count (`View.mostColumns`): 6 overlap columns with one day column, 5
  with up to 3, 4 with up to 7, else 3. `Layout.limit` keeps a cluster's first `n - 1`
  columns (spans cut to them) and gives the last to a "+n" button over the time of the
  events it hides. The button is a stop of the events' roving (after the events that start
  with it; its key starts with a control character, so it never meets an application key);
  Enter, Space or a click opens a `klar-popup` dialog listing the hidden events, focused on
  open; Escape or a click away closes it and focus goes back to the button; Tab closes it
  quietly; picking an event sends `onOpen` and closes it. The hidden events are not in the
  arrow-key order, so they are not grabbed with the keyboard from the grid; they are opened
  from the list. Not `Klar.Popover` itself: its trigger and state are its own, and the
  list must live inside the grid's state (`overflow`).
- **The just-moved event is never behind "+n" (run 41, HANDOFF-B B27 Northstar N10).** The
  cap is intended (FullCalendar's `eventMaxStack` with its "+more" link is the model; Google
  Calendar draws every column ever narrower, which at 4+ columns in a week leaves no room
  for a title), and nothing is dropped: every event of a capped cluster is either drawn or
  in the "+n" list (`Layout.limit` puts each piece in `shown` or in a `More`'s `keys`;
  tested for every key). The N10 report was two things: (1) the button's text is "+n" (its
  name "n more events, <day> <from>–<to>"), so a test looking for "+1 more" text finds
  nothing; (2) the real bug: the layout sorts a cluster by (start, longer first, key), so
  a short event dropped into a full cluster landed past the cap and went behind "+n" right
  after the drop, and the focus that a drop gives back to the moved event had no element
  to go to. Now `View` lays out with `Layout.limitKeeping` of the event of the last
  finished move or resize (`model.finished`, by keyboard or pointer). Not the roving
  focus (`model.event`): a first try kept that, and a press that starts a drag then
  re-laid the cluster out under the pointer (Northstar J2/J3/Undo flaked). The kept event,
  when the cap would hide it, takes the cluster's last drawn column (`n - 2`) over its time,
  one column wide; the event in that column that overlaps it goes into the "+n" list, and
  events that spanned over that column are cut before it. Nothing else moves. A held event
  keeps its own rule (laid out on its own over the cluster, drawn where it would land).
  The layout is computed from the data at every view, so a moved event is laid out again
  wherever the application's data puts it (also out of a full cluster: then all fit and
  "+n" goes away). Tests: `tests/TimeGridResourceTest.elm` "every overlapping event is
  drawn or listed under +n".
- **All-day "+n more".** More than 3 lanes: the first 3 are drawn and a "+n more" button
  (n = hidden bars) takes a lane of its own over all columns; pressed, every lane is drawn
  and it says "Show fewer" (`aria-expanded`). It is the all-day group's first child, so it
  stays the same element and keeps the focus, and a Tab stop of its own, drawn only when
  needed.
- **Already done by S2-S6** and kept: resource columns (day-major, resource label in the
  header), moves between resources (Left/Right with the keyboard, across columns with the
  pointer; tested in `TimeGridGrabTest`), cut texts "starts 06:30" / "ends 20:00", edge
  marks, the look classes (tone, category 1-8, tentative, cancelled, pending, locked) on
  tokens, `maxHeight` and `reveal`.
- **Lines of an event** (`css/TimeGrid.css`, `klar-time-grid__event--timed`): the title is
  always whole, then the time, then the detail, each only when all of the line fits. The
  stylesheet decides it (a line that does not fit wraps into a second column that is
  clipped), so it holds for every density, slot length and font size with no arithmetic in Elm.
- **Since done:** headers in two rows for resources (day once over its resources; for one
  day its date stands at the start and stays in view while the resources scroll sideways), and
  horizontal scroll past a minimum column width with sticky hours (`inset-inline-start`, so on
  the right in a right-to-left page) and a sticky header, `scroll-padding` that keeps a focused
  slot clear of both; browser-tested with a week of five docks and a day of twelve.
- **Open:** a browser pass of the "+n" popup
  near the bottom edge and in a scrolled body (the absolute fallback is clipped by the
  body without CSS anchor positioning).

## Calendar looks (northstar, T22 item 9)

- **Keyboard keys in the module docs.** The module documentation (and so
  `ai/modules/Klar.TimeGrid.md`) now names the keys of both Tab stops, read from
  `Core.eventKeys`, `Core.grabKeys` and `Core.slotKeys`: Space picks an event up (Enter
  opens it; it does not pick up), arrows move it, Shift+Up/Down change its end, Enter or
  Space drops, Escape or Tab puts it back.
- **Event colour: no new function.** `category 1..8` already gives the eight chart series
  slots (`--klar-chart-1..8`, per theme and per mode), drawn as a 14 % tint behind the
  theme's text with the full colour on the leading edge, so the text contrast is the
  theme's own in light and dark; in forced colors every event is `CanvasText` on `Canvas`.
  Its docs now say it is the calendar's colour and that a colour is never the only sign.
  Rejected: a `Color` or 24-colour palette (raw colours cannot be checked for contrast or
  follow the theme; a ninth calendar shares a slot, `modBy 8`); a third colour vocabulary
  beside `Tone` and the chart slots.
- **`declined`, apart from `cancelled`.** Declined means the event still takes place and
  this person does not go; cancelled means it does not take place. The two were one
  (`cancelled` said "cancelled" for both), which a screen reader user could not tell
  apart. `declined` is outlined with no fill (keeping the calendar's colour on the border)
  and its title struck through, said "declined" / "avslått"; `cancelled` stays muted and
  struck through, "cancelled" / "avlyst". In a "+n" list both are struck through. Forced
  colors: tentative keeps a `GrayText` stripe (`forced-color-adjust: none`), declined a
  `Canvas` fill and the line-through. Rejected: a `response` attribute with a union
  (`Accepted | Tentative | Declined | NeedsAction`), which would duplicate `tentative` and
  add an exposed union for one more word.
- **Background ranges are events with `background`.** One `EventAttribute`, not a grid
  attribute: out of office, holidays and other people's busy time are events of the
  application's data anyway (they come with the period's `remote`, and have ids), and the
  existing `When` (timed or all days), `resource`, `tone` and `category` say everything
  else. The view sets them apart before anything else (`View.view`, partition of the
  prepared list; `MonthView` filters them out of the `Remote`), so they never reach the
  layout, the keyboard spots, the "+n" lists, the drag or the all-day lanes. Drawn per
  column as `klar-time-grid__background` (absolute, first child of the column group, so
  the events lie over it), cut at midnight and at the shown hours, a hatched tint of
  their colour with a 2 px edge and the title small at the top, `aria-hidden`; the
  focused slot says the titles of the ranges over its first minute before the event
  count. A period with only background ranges says "No events". An unknown resource is
  warned about like an event's. Not drawn in a month. Rejected: `backgroundRanges :
  List {...}` plus `resourceBackgroundRanges : Ids r -> ...` on the grid (two functions,
  a second data channel outside `remote` with its own loading story); drawing them in the
  slot cells (would break the lazy slot rows, which are keyed by the column text);
  putting the titles in the column group's `aria-label` (heard only on the events' Tab
  stop, where they are not).
- **After REVIEW22.** Backgrounds go through the same first-wins dedupe as events,
  before the partition, so two ranges with one id, or a range and an event with one id,
  draw the first and show the duplicate warning (no repeated keys in a keyed column).
  `placeBackdrops` makes wall minutes once per range and groups the ranges by resource,
  so a column scans only its own (a week of 20 people with 2 000 busy ranges is 4 000
  zone conversions per view, not 560 000). Pieces of a column that start within a slot of each other
  write their titles once, joined ("Holiday, Out of office"), on the first; tints of
  ranges over each other add up (documented). A focused slot says every range drawn over
  any part of it, not only its first minute. Forced colors: the title has no `Canvas`
  box (it hid the focused slot's `Highlight` outline); the hatching starts below the
  title's line instead, which stays transparent. The default edge is `text-secondary`
  (the tint stays `border-strong`); a tone or a category colors the edge. All-day ranges
  shade only the hours, not the all-day row (documented).
- **Open:** a browser pass of the hatching in dark mode and forced colors, whether a
  month (or the all-day row) should tint the days of an all-day background range (a
  holiday), and a test of a range over the spring-forward gap (it hatches over the
  skipped hour; on the fall-back day a range from the first 02:00 to the second has no
  length and is not drawn, as an event).
