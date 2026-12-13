module Klar.TimeGrid.Slots exposing
    ( Cell, Column, Grid
    , rows, exists, existing
    , up, down, left, right, home, end, firstCell, lastCell, at
    , shiftedCell, todayCell
    , selectionBounds, selectionTimes
    , countText
    )

{-| The slot grid's keyboard, as pure functions over the shown columns: where an arrow,
Home/End or Ctrl+Home/End goes, what a page or today does to the focused cell, and
the moments of a new-event selection. Not exposed; `Klar.TimeGrid.Core` turns the
targets into messages (`slotKeys`) and applies them (`updateSlots`).

Invariants:

  - A cell is never inside a skipped stretch of the wall clock (the hour the clock is
    put forward): every target is a cell that exists, so the Tab stop and a selection's
    ends never sit in a row that has no moment. A selection may span the gap; its
    moments then hold the true length (01:30 to 03:30 on the spring morning is one hour).
  - Up and Down stay in the column; Left and Right keep the minute when the cell
    exists there, else take the nearest one that does (later first). Left from the first
    column and Right from the last go to the period before or after (the date that shows
    it), like `Klar.Calendar` at the edge of a month.
  - Nothing here reads the application's events; counts come from the view.

@docs Cell, Column, Grid
@docs rows, exists, existing
@docs up, down, left, right, home, end, firstCell, lastCell, at
@docs shiftedCell, todayCell
@docs selectionBounds, selectionTimes
@docs countText

-}

import Klar.Date as Date exposing (Date)
import Klar.Locale as Locale exposing (Locale)
import Klar.TimeGrid.Layout as Layout
import Klar.TimeGrid.Span as Span exposing (Span)
import Klar.TimeGrid.Wall as Wall
import Time


{-| A slot cell: the date and resource key of its column, the minute of the day it
starts at (the same shape as `Core.Cell`).
-}
type alias Cell =
    { date : Date, resource : Maybe String, minute : Int }


{-| A shown column.
-}
type alias Column =
    { date : Date, resource : Maybe String }


{-| What the keys need to know of the grid as drawn (`Core.Context` has it).
-}
type alias Grid a =
    { a
        | columns : List Column
        , slot : Int
        , hours : Layout.Hours
        , zone : Time.Zone
    }



-- ROWS


{-| The minutes of the day of the shown rows.
-}
rows : Grid a -> List Int
rows grid =
    let
        slot =
            max 1 grid.slot
    in
    List.range 0 ((grid.hours.to - grid.hours.from) // slot - 1)
        |> List.map (\r -> grid.hours.from + r * slot)


{-| Whether the cell at a minute of the day of a date exists (is not in a skipped
stretch of the wall clock).
-}
exists : Time.Zone -> Date -> Int -> Bool
exists zone date minute =
    not (inGaps (Wall.skipped zone date) minute)


inGaps : List { from : Int, to : Int } -> Int -> Bool
inGaps gaps minute =
    List.any (\r -> r.from <= minute && minute < r.to) gaps


{-| The rows of a date that exist, in order.
-}
existing : Grid a -> Date -> List Int
existing grid date =
    let
        gaps =
            Wall.skipped grid.zone date
    in
    List.filter (\m -> not (inGaps gaps m)) (rows grid)



-- MOVES


{-| The cell above in the same column.
-}
up : Grid a -> Cell -> Maybe Cell
up grid cell =
    existing grid cell.date
        |> List.filter (\m -> m < cell.minute)
        |> List.reverse
        |> List.head
        |> Maybe.map (\m -> { cell | minute = m })


{-| The cell below in the same column.
-}
down : Grid a -> Cell -> Maybe Cell
down grid cell =
    existing grid cell.date
        |> List.filter (\m -> m > cell.minute)
        |> List.head
        |> Maybe.map (\m -> { cell | minute = m })


{-| The first cell of the column that exists.
-}
home : Grid a -> Cell -> Maybe Cell
home grid cell =
    existing grid cell.date
        |> List.head
        |> Maybe.map (\m -> { cell | minute = m })


{-| The last cell of the column that exists.
-}
end : Grid a -> Cell -> Maybe Cell
end grid cell =
    existing grid cell.date
        |> List.reverse
        |> List.head
        |> Maybe.map (\m -> { cell | minute = m })


{-| The first cell of the first column.
-}
firstCell : Grid a -> Maybe Cell
firstCell grid =
    List.head grid.columns
        |> Maybe.andThen (\col -> at grid col 0)


{-| The last cell of the last column.
-}
lastCell : Grid a -> Maybe Cell
lastCell grid =
    List.head (List.reverse grid.columns)
        |> Maybe.andThen (\col -> at grid col 1440)


{-| The cell in the column to the left: the period before from the first column.
-}
left : Grid a -> Span -> Date -> Cell -> Maybe Cell
left grid span shown cell =
    sideways grid span shown -1 cell


{-| The cell in the column to the right: the period after from the last column.
-}
right : Grid a -> Span -> Date -> Cell -> Maybe Cell
right grid span shown cell =
    sideways grid span shown 1 cell


sideways : Grid a -> Span -> Date -> Int -> Cell -> Maybe Cell
sideways grid span shown direction cell =
    let
        index =
            grid.columns
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, col ) -> col.date == cell.date && col.resource == cell.resource)
                |> List.head
                |> Maybe.map Tuple.first

        count =
            List.length grid.columns

        resources =
            case grid.columns of
                col :: _ ->
                    grid.columns |> List.filter (\other -> other.date == col.date) |> List.map .resource

                [] ->
                    []
    in
    case index of
        Just i ->
            if i + direction >= 0 && i + direction < count then
                List.drop (i + direction) grid.columns
                    |> List.head
                    |> Maybe.andThen (\col -> at grid col cell.minute)

            else if direction < 0 then
                -- the last column of the period before
                Maybe.map2 (\date resource -> { date = date, resource = resource })
                    (Span.dates span (Span.previous span shown) |> List.reverse |> List.head)
                    (List.reverse resources |> List.head)
                    |> Maybe.andThen (\col -> at grid col cell.minute)

            else
                Maybe.map2 (\date resource -> { date = date, resource = resource })
                    (Span.dates span (Span.next span shown) |> List.head)
                    (List.head resources)
                    |> Maybe.andThen (\col -> at grid col cell.minute)

        Nothing ->
            Nothing


{-| The cell of a column at a minute when it exists, else the nearest later one that
does, else the nearest earlier one.
-}
at : Grid a -> Column -> Int -> Maybe Cell
at grid col minute =
    let
        there =
            existing grid col.date

        later =
            List.filter (\m -> m >= minute) there |> List.head

        earlier =
            List.filter (\m -> m < minute) there |> List.reverse |> List.head
    in
    (case later of
        Just m ->
            Just m

        Nothing ->
            earlier
    )
        |> Maybe.map (\m -> { date = col.date, resource = col.resource, minute = m })



-- PERIODS


{-| The focused cell after the shown date moved from one date to another: the same
place in the new period (its date moved by as many days as the first shown date).
-}
shiftedCell : Span -> Date -> Date -> Cell -> Cell
shiftedCell span before after cell =
    let
        days =
            Date.toEpochDay (Span.range span after).from - Date.toEpochDay (Span.range span before).from
    in
    { cell | date = Date.addDays days cell.date }


{-| The focused cell after "today": today's date when the span shows it, else the
nearest shown date (a work week shown on a Saturday), same resource and minute.
-}
todayCell : Span -> Date -> Cell -> Cell
todayCell span today cell =
    let
        range =
            Span.range span today

        date =
            if Date.compare today range.from == LT then
                range.from

            else if Date.compare today range.to == GT then
                range.to

            else
                today
    in
    { cell | date = date }



-- SELECTION


{-| A selection's first and last cell minutes, in order (it may have been extended
upward from where it started).
-}
selectionBounds : { a | anchor : Cell, end : Cell } -> { first : Int, last : Int }
selectionBounds selection =
    { first = min selection.anchor.minute selection.end.minute
    , last = max selection.anchor.minute selection.end.minute
    }


{-| The moments a selection covers: from the start of its first cell to the end of
its last one (`slot` minutes later), with the rules of `Wall.toMoment` (the first pass
of a repeated time, the end of a skipped stretch).
-}
selectionTimes : Time.Zone -> Int -> { a | anchor : Cell, end : Cell } -> { start : Time.Posix, end : Time.Posix }
selectionTimes zone slot selection =
    let
        bounds =
            selectionBounds selection
    in
    { start = Wall.slotMoment zone selection.anchor.date bounds.first
    , end = Wall.slotMoment zone selection.anchor.date (bounds.last + slot)
    }



-- TEXT


{-| How many events cover a cell, in words: "no events", "1 event", "3 events".
-}
countText : Locale -> Int -> String
countText locale n =
    if n == 0 then
        Locale.pick locale { en = "no events", nb = "ingen hendelser" }

    else if n == 1 then
        Locale.pick locale { en = "1 event", nb = "1 hendelse" }

    else
        Locale.pick locale { en = String.fromInt n ++ " events", nb = String.fromInt n ++ " hendelser" }
