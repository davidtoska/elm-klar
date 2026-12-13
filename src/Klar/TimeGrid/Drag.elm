module Klar.TimeGrid.Drag exposing
    ( Press, Gesture(..), Point, Sample, Target(..)
    , threshold, longPressMs, edgeHoldMs, waitsForLongPress, holdsAtEdge
    , offset, passed, columnAt, beyond, target, when
    )

{-| The time grid's pointer, as pure functions: when a press becomes a drag, and
where a drag would create, move or resize an event. Not exposed; `Klar.TimeGrid.Core`
keeps the gesture in its state (`updateDrag`) and the view decodes the presses and
draws the preview. The technique is `Klar.Sortable`'s.

Invariants:

  - A mouse press becomes a drag once the pointer has moved `threshold` (4) CSS
    pixels; until then a release is a plain click (it opens an event, or creates an
    event of one slot on the slot clicked: `Core.updateDrag`). A finger or a pen
    becomes a drag after a long press (`longPressMs`, 500 ms, a `Process.sleep` with a
    counter); moving first is a scroll, so the press is dropped. A tap on a slot
    creates nothing (it would make an event of every scroll that stops); a tap on an
    event opens it.
  - Positions are in the coordinates of the scrolling body's content: the pointer's
    `clientX`/`clientY` plus the body's `scrollLeft`/`scrollTop`, decoded with every
    sample and on the body's `scroll` event. A drag therefore stays under the pointer
    when the body scrolls under it (a mouse wheel during a drag). There is no
    auto-scroll at the edges (as `Klar.Sortable`); a finger's drag does not scroll
    (the view prevents `touchmove` while it lasts).
  - The column under the pointer is the pressed column plus whole column widths from
    where the pointer was in it, counted from the start edge (mirrored when the grid
    is right to left, `rtl`); the rows move in whole slots (half a slot rounds).
    A move past the first or last column stays on it (`beyond` tells). A mouse held
    there for `edgeHoldMs` shows the period after or before (`period`), again once
    the mouse has moved on past the edge; a finger or a pen stays, and the grid says to drop it there and
    go on in the next period (moving the page under a finger would end the gesture).
    Create stays in its column, from the slot pressed to the slot under the pointer;
    a slot that does not exist (the hour the clock is put forward) is never an end.
  - A move keeps the event's wall length (and, on the drop, its true length: see
    `Grab.target`); a start that moved snaps to the slot boundaries and stays inside
    the shown hours of its day. A resize moves the end in slots, never closer than one
    slot to the start and never past the shown hours of the start's day. A press that
    has not moved a whole slot or column changes nothing.

@docs Press, Gesture, Point, Sample, Target
@docs threshold, longPressMs, edgeHoldMs, waitsForLongPress, holdsAtEdge
@docs offset, passed, columnAt, beyond, target, when

-}

import Klar.Date as Date exposing (Date)
import Klar.TimeGrid.Grab as Grab
import Klar.TimeGrid.Layout as Layout
import Klar.TimeGrid.Slots as Slots
import Klar.TimeGrid.Wall as Wall
import Time


{-| A position in CSS pixels.
-}
type alias Point =
    { x : Float, y : Float }


{-| What a pointer event tells: where the pointer is in the window (`clientX`,
`clientY`), how far the body is scrolled, and which buttons are down (0 for a mouse
let go where the grid could not see it).
-}
type alias Sample =
    { client : Point, scroll : Point, buttons : Int }


{-| What a press knows, decoded by the view:

  - `gesture`: create in empty slots, move an event, resize an event's end;
  - `pointer`: `"mouse"`, `"touch"` or `"pen"`;
  - `at`: the pointer and the body's scroll at the press;
  - `column`: the index of the pressed column, `inColumn` the pointer inside it in
    pixels (`y` from the top of the first shown row), `columnWidth` and `slotHeight`
    its sizes;
  - `place`, `length`: the event's place (wall minutes) and true length in
    milliseconds (a move or resize; `Nothing` and 0 for create);
  - `columns`, `slot`, `hours`, `zone`: the grid as drawn, so a position turns into a
    time without the view;
  - `rtl`: the grid is drawn right to left (the nearest `dir` above it), so the first
    column is on the right and a move to the left goes to later columns;
  - `period`: the days the shown period has moved since the press (0 at the press): a
    mouse move held past the first or last column shows the period before or after
    (`Core.updateDrag`), and the columns under the pointer are then those days later.

-}
type alias Press =
    { gesture : Gesture
    , pointer : String
    , at : Sample
    , column : Int
    , rtl : Bool
    , period : Int
    , inColumn : Point
    , columnWidth : Float
    , slotHeight : Float
    , place : Maybe { resource : Maybe String, start : Int, end : Int }
    , length : Int
    , columns : List { date : Date, resource : Maybe String }
    , slot : Int
    , hours : Layout.Hours
    , zone : Time.Zone
    }


{-| What a press does, with the key of the event it holds.
-}
type Gesture
    = Creating
    | Moving String
    | Resizing String


{-| Where a drag would land: a new-event selection (create), or the event's place
(move and resize).
-}
type Target
    = Selecting { anchor : Slots.Cell, end : Slots.Cell, slot : Int }
    | Placing { resource : Maybe String, start : Int, end : Int }


{-| How far (CSS pixels) a mouse moves before a press is a drag.
-}
threshold : Float
threshold =
    4


{-| How long (milliseconds) a finger or a pen holds still before a press is a drag.
-}
longPressMs : Float
longPressMs =
    500


{-| How long (milliseconds) a mouse move is held past the first or last column before
the grid shows the period after or before.
-}
edgeHoldMs : Float
edgeHoldMs =
    600


{-| Whether a move held past the edge goes on into the next period: a mouse moving an
event. A finger or a pen stays at the edge (the element under it may go away with the
period, and the browser would take the gesture for a scroll).
-}
holdsAtEdge : Press -> Bool
holdsAtEdge press =
    case press.gesture of
        Moving _ ->
            press.pointer == "mouse"

        _ ->
            False


{-| Whether a press waits for a long press (a finger or a pen) rather than for the
threshold (a mouse).
-}
waitsForLongPress : Press -> Bool
waitsForLongPress press =
    press.pointer /= "mouse"


{-| How far the pointer is from the press, in the body's content (scroll included).
-}
offset : Press -> Sample -> Point
offset press sample =
    { x = (sample.client.x + sample.scroll.x) - (press.at.client.x + press.at.scroll.x)
    , y = (sample.client.y + sample.scroll.y) - (press.at.client.y + press.at.scroll.y)
    }


{-| Whether the pointer has gone `threshold` pixels from the press.
-}
passed : Press -> Sample -> Bool
passed press sample =
    let
        d =
            offset press sample
    in
    d.x * d.x + d.y * d.y >= threshold * threshold


{-| The index of the column under the pointer, `dx` pixels from the press, kept
inside the shown columns.
-}
columnAt : Press -> Float -> Int
columnAt press dx =
    if press.columnWidth <= 0 then
        press.column

    else
        clamp 0
            (max 0 (List.length press.columns - 1))
            (press.column + floor (alongColumns press dx / press.columnWidth))


{-| The pointer's distance from the start edge of the pressed column (its left, or
its right in a right-to-left grid) after a move of `dx` pixels, so later columns are
always further along.
-}
alongColumns : Press -> Float -> Float
alongColumns press dx =
    if press.rtl then
        (press.columnWidth - press.inColumn.x) - dx

    else
        press.inColumn.x + dx


{-| Whether a move is held at an edge with the pointer past it: `Just True` past the
last column shown, `Just False` before the first, `Nothing` inside them, and always
for create and resize (they stay in their column).
-}
beyond : Press -> Sample -> Maybe Bool
beyond press sample =
    case press.gesture of
        Moving _ ->
            if press.columnWidth <= 0 then
                Nothing

            else
                let
                    raw =
                        press.column + floor (alongColumns press (offset press sample).x / press.columnWidth)
                in
                if raw < 0 then
                    Just False

                else if raw > List.length press.columns - 1 then
                    Just True

                else
                    Nothing

        _ ->
            Nothing


{-| Where the drag lands with the pointer at a sample; `Nothing` when the pressed
column is not drawn any more.
-}
target : Press -> Sample -> Maybe Target
target press sample =
    let
        d =
            offset press sample
    in
    case press.gesture of
        Creating ->
            creating press d

        Moving _ ->
            Maybe.map Placing (moving press d)

        Resizing _ ->
            Maybe.map Placing (resizing press d)


creating : Press -> Point -> Maybe Target
creating press d =
    columnOf press press.column
        |> Maybe.map
            (\col ->
                let
                    anchorMinute =
                        rowMinute press press.inColumn.y

                    endMinute =
                        existingToward press col.date anchorMinute (rowMinute press (press.inColumn.y + d.y))
                in
                Selecting
                    { anchor = { date = col.date, resource = col.resource, minute = anchorMinute }
                    , end = { date = col.date, resource = col.resource, minute = endMinute }
                    , slot = slotOf press
                    }
            )


{-| The minute of the day of the row at `y` pixels from the first shown row, kept in
the shown rows.
-}
rowMinute : Press -> Float -> Int
rowMinute press y =
    let
        slot =
            slotOf press

        rows =
            (press.hours.to - press.hours.from) // slot

        row =
            if press.slotHeight <= 0 then
                0

            else
                floor (y / press.slotHeight)
    in
    press.hours.from + clamp 0 (max 0 (rows - 1)) row * slot


{-| The minute itself when its cell exists, else the nearest cell toward the anchor
that does (the anchor exists: a press on a skipped cell is not taken).
-}
existingToward : Press -> Date -> Int -> Int -> Int
existingToward press date anchor minute =
    let
        slot =
            slotOf press

        go m guard =
            if guard <= 0 || m == anchor || Slots.exists press.zone date m then
                m

            else if m > anchor then
                go (m - slot) (guard - 1)

            else
                go (m + slot) (guard - 1)
    in
    go minute (1440 // slot)


moving : Press -> Point -> Maybe { resource : Maybe String, start : Int, end : Int }
moving press d =
    Maybe.map3
        (\place from to ->
            let
                slot =
                    slotOf press

                steps =
                    slotSteps press d.y

                withResources =
                    List.any (\col -> col.resource /= Nothing) press.columns

                shifted =
                    place.start + (Date.toEpochDay to.date + press.period - Date.toEpochDay from.date) * 1440

                base =
                    Wall.dayStart (Wall.dayOf shifted)

                start =
                    if steps == 0 then
                        shifted

                    else
                        clamp (base + press.hours.from) (base + press.hours.to - slot) (Wall.snapNearest slot (shifted + steps * slot))
            in
            { resource =
                if withResources then
                    to.resource

                else
                    place.resource
            , start = start
            , end = start + (place.end - place.start)
            }
        )
        press.place
        (columnOf press press.column)
        (columnOf press (columnAt press d.x))


resizing : Press -> Point -> Maybe { resource : Maybe String, start : Int, end : Int }
resizing press d =
    press.place
        |> Maybe.map
            (\place ->
                let
                    slot =
                        slotOf press

                    steps =
                        slotSteps press d.y

                    limit =
                        Wall.dayStart (Wall.dayOf place.start) + press.hours.to
                in
                if steps == 0 then
                    place

                else
                    { place | end = max (place.start + slot) (min limit (Wall.snapNearest slot (place.end + steps * slot))) }
            )


{-| Whole slots in `dy` pixels, half a slot rounding away from zero.
-}
slotSteps : Press -> Float -> Int
slotSteps press dy =
    if press.slotHeight <= 0 then
        0

    else
        round (dy / press.slotHeight)


slotOf : Press -> Int
slotOf press =
    max 1 press.slot


columnOf : Press -> Int -> Maybe { date : Date, resource : Maybe String }
columnOf press index =
    if index < 0 then
        Nothing

    else
        List.drop index press.columns |> List.head


{-| The time a drop gives, as moments: a selection from the start of its first slot
to the end of its last (`Slots.selectionTimes`), a place by `Grab.target` (a start in
the skipped hour moves to its end; a move keeps the true length).
-}
when : Press -> Target -> { start : Time.Posix, end : Time.Posix }
when press landing =
    case landing of
        Selecting selection ->
            Slots.selectionTimes press.zone (slotOf press) selection

        Placing place ->
            let
                from =
                    Maybe.withDefault place press.place
            in
            case Grab.target press.zone { from = from, to = place, length = press.length, allDay = False } of
                Grab.TimedTarget t ->
                    t

                Grab.DaysTarget _ ->
                    -- not reached: a pointer moves timed events only
                    { start = Wall.toMoment press.zone place.start, end = Wall.toMoment press.zone place.end }
