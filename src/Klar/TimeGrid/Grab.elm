module Klar.TimeGrid.Grab exposing
    ( Place, Spot, Geometry, Target(..), Moving
    , previous, next, nearestBeside, first, last
    , moveVertical, moveSideways, resizeEnd, beyondEdge, carry
    , target
    )

{-| The events' keyboard, as pure functions: which event an arrow goes to, and where
a grabbed event goes on an arrow or Shift+arrow. Not exposed; `Klar.TimeGrid.Core`
turns the targets into messages (`eventKeys`) and applies them (`updateGrab`).

Invariants:

  - Places are wall minutes (`Wall.minute`). Up and Down snap the start to the slot
    boundaries (an event at 10:07 goes to 10:30 and 10:00), step over a skipped stretch
    of the wall clock, and keep the start inside the shown hours of its day. Shift+Up and
    Shift+Down move the end the same way and never leave less than one slot.
  - Left and Right move to the next shown column (a day, or a resource of a day) at
    the same wall time; an all-day bar moves by a day. Past the shown columns the
    move goes on into the period after or before (`carry`), to its first or last column.
  - The moments of a drop (`target`) follow `Wall.toMoment`: a start in a skipped stretch
    moves to its end (02:30 on the spring morning is dropped at 03:00). A move that keeps
    the wall length keeps the event's true length (an hour is an hour across a change
    of the clock); a resize ends at the wall time of the new end.

@docs Place, Spot, Geometry, Target, Moving
@docs previous, next, nearestBeside, first, last
@docs moveVertical, moveSideways, resizeEnd, beyondEdge, carry
@docs target

-}

import Klar.Date as Date exposing (Date)
import Klar.TimeGrid.Layout as Layout
import Klar.TimeGrid.Wall as Wall
import Time


{-| Where an event is or would be (the same shape as `Core.Place`).
-}
type alias Place =
    { resource : Maybe String, start : Int, end : Int }


{-| What the keys need of an event as drawn (a part of `Core.Spot`).
-}
type alias Spot a =
    { a | key : String, column : Int, top : Int, allDay : Bool }


{-| What the keys need of the grid as drawn (`Core.Context` has it).
-}
type alias Geometry a =
    { a
        | columns : List { date : Date, resource : Maybe String }
        , slot : Int
        , hours : Layout.Hours
        , zone : Time.Zone
    }


{-| A grab as the drop needs it: where the event was and would go, its true length
in milliseconds, and whether it is an event over whole days.
-}
type alias Moving a =
    { a | from : Place, to : Place, length : Int, allDay : Bool }


{-| The time a drop gives: moments, or whole dates (inclusive).
-}
type Target
    = TimedTarget { start : Time.Posix, end : Time.Posix }
    | DaysTarget { from : Date, to : Date }



-- NAVIGATION


{-| The event before in keyboard order: the one above in the same column for a timed
event, the one before in the list for an all-day bar.
-}
previous : List (Spot a) -> Spot a -> Maybe (Spot a)
previous spots spot =
    List.reverse (List.filter (sameRun spot) (before spot.key spots)) |> List.head


{-| The event after in keyboard order: the one below in the same column for a timed
event, the one after in the list for an all-day bar.
-}
next : List (Spot a) -> Spot a -> Maybe (Spot a)
next spots spot =
    List.filter (sameRun spot) (after spot.key spots) |> List.head


sameRun : Spot a -> Spot a -> Bool
sameRun spot other =
    spot.allDay || other.column == spot.column


before : String -> List (Spot a) -> List (Spot a)
before key spots =
    case spots of
        s :: rest ->
            if s.key == key then
                []

            else
                s :: before key rest

        [] ->
            []


after : String -> List (Spot a) -> List (Spot a)
after key spots =
    case spots of
        s :: rest ->
            if s.key == key then
                rest

            else
                after key rest

        [] ->
            []


{-| The timed event nearest in time in the nearest column to the left (-1) or right
(+1) that has timed events. For an all-day bar, the bar before or after.
-}
nearestBeside : List (Spot a) -> Int -> Spot a -> Maybe (Spot a)
nearestBeside spots direction spot =
    if spot.allDay then
        if direction < 0 then
            List.reverse (before spot.key spots) |> List.head

        else
            after spot.key spots |> List.head

    else
        let
            timed =
                List.filter (\s -> not s.allDay) spots

            columns =
                timed
                    |> List.map .column
                    |> List.filter
                        (\c ->
                            if direction < 0 then
                                c < spot.column

                            else
                                c > spot.column
                        )

            column =
                if direction < 0 then
                    List.maximum columns

                else
                    List.minimum columns
        in
        column
            |> Maybe.andThen
                (\c ->
                    timed
                        |> List.filter (\s -> s.column == c)
                        |> List.sortBy (\s -> abs (s.top - spot.top))
                        |> List.head
                )


{-| The first event of the view.
-}
first : List (Spot a) -> Maybe (Spot a)
first =
    List.head


{-| The last event of the view.
-}
last : List (Spot a) -> Maybe (Spot a)
last spots =
    List.head (List.reverse spots)



-- MOVES


{-| The place one slot earlier (-1) or later (+1), keeping the wall length: the start
snaps to a slot boundary, skips a stretch that does not exist, and stays inside the
shown hours of its day. `Nothing` at the edge.
-}
moveVertical : Geometry a -> Int -> Place -> Maybe Place
moveVertical grid direction place =
    let
        slot =
            max 1 grid.slot

        base =
            Wall.dayStart (Wall.dayOf place.start)

        top =
            base + grid.hours.from

        bottom =
            base + grid.hours.to - slot

        go start guard =
            let
                stepped =
                    if direction > 0 then
                        max top (Wall.snapDown slot start + slot)

                    else
                        min bottom (stepUp slot start)
            in
            if guard <= 0 || stepped < top || stepped > bottom || stepped == start then
                Nothing

            else if Wall.exists grid.zone stepped then
                Just stepped

            else
                go stepped (guard - 1)
    in
    go place.start (1440 // slot)
        |> Maybe.map (\start -> { place | start = start, end = start + (place.end - place.start) })


stepUp : Int -> Int -> Int
stepUp slot m =
    if Wall.snapDown slot m == m then
        m - slot

    else
        Wall.snapDown slot m


{-| The end one slot earlier (-1) or later (+1): it snaps to a slot boundary, skips a
stretch that does not exist, never comes closer than one slot to the start, and never
goes past the shown hours of the start's day. `Nothing` at the edge.
-}
resizeEnd : Geometry a -> Int -> Place -> Maybe Place
resizeEnd grid direction place =
    let
        slot =
            max 1 grid.slot

        limit =
            Wall.dayStart (Wall.dayOf place.start) + grid.hours.to

        shortest =
            place.start + slot

        go end guard =
            let
                stepped =
                    if direction > 0 then
                        max shortest (Wall.snapDown slot end + slot)

                    else
                        max shortest (stepUp slot end)
            in
            if guard <= 0 || stepped > limit || stepped == end then
                Nothing

            else if direction < 0 && stepped > end then
                Nothing

            else if Wall.exists grid.zone stepped || stepped == limit then
                Just stepped

            else
                go stepped (guard - 1)
    in
    go place.end (1440 // slot)
        |> Maybe.map (\end -> { place | end = end })


{-| The place in the column to the left (-1) or right (+1) at the same wall time (an
all-day bar: a day earlier or later), never past the shown columns. Without resources
the resource of the place is kept.
-}
moveSideways : Geometry a -> Bool -> Int -> Place -> Maybe Place
moveSideways grid bar direction place =
    let
        day =
            Wall.dayOf place.start

        withResources =
            List.any (\col -> col.resource /= Nothing) grid.columns

        matches col =
            col.date == day && (not withResources || col.resource == place.resource)

        index =
            grid.columns
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, col ) -> matches col)
                |> List.head
                |> Maybe.map Tuple.first

        dates =
            List.map .date grid.columns
    in
    if bar then
        let
            moved =
                { place | start = place.start + direction * 1440, end = place.end + direction * 1440 }
        in
        if List.member (Wall.dayOf moved.start) dates then
            Just moved

        else
            Nothing

    else
        index
            |> Maybe.andThen (\i -> List.drop (i + direction) grid.columns |> List.head |> keepIf (i + direction >= 0))
            |> Maybe.map
                (\col ->
                    let
                        start =
                            Wall.dayStart col.date + Wall.minuteOfDay place.start
                    in
                    { resource =
                        if withResources then
                            col.resource

                        else
                            place.resource
                    , start = start
                    , end = start + (place.end - place.start)
                    }
                )


{-| Whether a move to the column to the left (-1) or right (+1) would leave the shown
columns: `Just True` past the last, `Just False` before the first, `Nothing` when it
would not (it lands, or cannot move for another reason, such as a bar that begins
days before the shown period and is still before it a day later). An all-day bar
looks at the day it would start on; a timed event at its column.
-}
beyondEdge : Geometry a -> Bool -> Int -> Place -> Maybe Bool
beyondEdge grid bar direction place =
    let
        dates =
            List.map (.date >> Date.toEpochDay) grid.columns

        earliest =
            List.minimum dates

        latest =
            List.maximum dates

        day =
            Date.toEpochDay (Wall.dayOf place.start)
    in
    if bar then
        case ( earliest, latest ) of
            ( Just f, Just l ) ->
                if direction > 0 && day + 1 > l then
                    Just True

                else if direction < 0 && day - 1 < f then
                    if day >= f then
                        Just False

                    else
                        Nothing

                else
                    Nothing

            _ ->
                Nothing

    else
        let
            withResources =
                List.any (\col -> col.resource /= Nothing) grid.columns

            index =
                grid.columns
                    |> List.indexedMap Tuple.pair
                    |> List.filter (\( _, col ) -> Date.toEpochDay col.date == day && (not withResources || col.resource == place.resource))
                    |> List.head
                    |> Maybe.map Tuple.first
        in
        case index of
            Just i ->
                if direction > 0 && i + 1 >= List.length grid.columns then
                    Just True

                else if direction < 0 && i - 1 < 0 then
                    Just False

                else
                    Nothing

            Nothing ->
                Nothing


{-| The place a move past the last (`True`) or before the first column shown takes in
the period after or before, whose dates are given: its first or last column (the
first or last resource of its first or last day) at the same wall time, or for an
all-day bar its first or last day, keeping the wall length. The columns of the new
period are the shown resources over its dates, as the view draws them. `Nothing`
without columns or dates.
-}
carry : Geometry a -> List Date -> Bool -> Bool -> Place -> Maybe Place
carry grid dates bar later place =
    let
        resources =
            case grid.columns of
                firstColumn :: _ ->
                    grid.columns
                        |> List.filter (\col -> col.date == firstColumn.date)
                        |> List.map .resource

                [] ->
                    []

        withResources =
            List.any (\r -> r /= Nothing) resources

        columns =
            List.concatMap (\d -> List.map (\r -> { date = d, resource = r }) resources) dates

        landing =
            if later then
                List.head columns

            else
                List.head (List.reverse columns)
    in
    landing
        |> Maybe.map
            (\col ->
                let
                    start =
                        if bar then
                            Wall.dayStart col.date

                        else
                            Wall.dayStart col.date + Wall.minuteOfDay place.start
                in
                { resource =
                    if withResources && not bar then
                        col.resource

                    else
                        place.resource
                , start = start
                , end = start + (place.end - place.start)
                }
            )


keepIf : Bool -> Maybe a -> Maybe a
keepIf ok value =
    if ok then
        value

    else
        Nothing



-- DROP


{-| The time a grab would be dropped at.
-}
target : Time.Zone -> Moving a -> Target
target zone grab =
    if grab.allDay then
        DaysTarget { from = Wall.dayOf grab.to.start, to = Wall.dayOf (max grab.to.start (grab.to.end - 1)) }

    else
        let
            start =
                Wall.toMoment zone grab.to.start

            end =
                if grab.to.end - grab.to.start == grab.from.end - grab.from.start then
                    Time.millisToPosix (Time.posixToMillis start + grab.length)

                else
                    Wall.toMoment zone grab.to.end
        in
        TimedTarget { start = start, end = end }
