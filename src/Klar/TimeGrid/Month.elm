module Klar.TimeGrid.Month exposing
    ( Item, Piece, More, Layout
    , layout, layoutHolding, weeks, byDay
    , lastDay, moveBy, resizeBy
    )

{-| The layout of a month of a time grid (`TimeGrid.month`): which weeks are shown,
and the events of each week as pieces in lanes, with what does not fit behind a "+n
more" per day. Pure, so it is tested without a view. Not exposed.

The rules, the usual ones of a calendar's month view:

  - The weeks are whole weeks; each is laid out on its own. An event over several
    days is a bar, cut at the end of a week and drawn again in the next one
    (`continuesBefore`, `continuesAfter`).
  - Order: earlier first day first; then longer first; then bars (all-day or over
    several days) before timed events of one day; then the earlier start; then the
    order the application gave. Each piece takes the first lane that is free from its
    first day to its last (first fit).
  - Lanes from `lanes` on are hidden: each day counts the hidden pieces that cover it
    (`More`), whose list shows every event of the day.
  - The `head` of an event is its first piece that is drawn: the only one the
    keyboard reaches and a screen reader hears, with the event's whole range.

@docs Item, Piece, More, Layout
@docs layout, layoutHolding, weeks, byDay
@docs lastDay, moveBy, resizeBy

-}

import Dict
import Klar.Date as Date exposing (Date)
import Set


{-| An event as the month sees it: its key, the first and last date it covers
(inclusive), whether it is a bar (all day, or over more than one day) and the minute
of the day it starts at (for the order of timed events; 0 for a bar).
-}
type alias Item =
    { key : String, from : Date, to : Date, bar : Bool, minute : Int }


{-| A piece of an event in a week: the week (0 is the first shown), its first and
last day in the week (0 to 6), its lane (0 is the top), whether it is the event's
head, and whether it goes on before or after the week.
-}
type alias Piece =
    { key : String
    , week : Int
    , first : Int
    , last : Int
    , lane : Int
    , head : Bool
    , continuesBefore : Bool
    , continuesAfter : Bool
    }


{-| A day with hidden pieces: its week and day in the week, its date, and the keys of
the events hidden on it, in order.
-}
type alias More =
    { week : Int, day : Int, date : Date, keys : List String }


{-| The shown weeks (their first days), the pieces drawn (lanes under the limit) and
the days with hidden pieces.
-}
type alias Layout =
    { weeks : List Date, pieces : List Piece, more : List More }


{-| The first days of the weeks in a range of whole weeks (inclusive).
-}
weeks : { from : Date, to : Date } -> List Date
weeks range =
    List.range 0 (Date.diffDays range.from range.to // 7)
        |> List.map (\w -> Date.addDays (w * 7) range.from)


{-| Lays out the events in the weeks of a range, showing `lanes` lanes per week.
-}
layout : Int -> { from : Date, to : Date } -> List Item -> Layout
layout =
    layoutHolding Nothing


{-| `layout` with one event held by the keyboard (its key): in each week it is placed
before the others, in the first lane, so it is always drawn (never behind "+n more")
and keeps the focus while it moves. The others keep their order after it.
-}
layoutHolding : Maybe String -> Int -> { from : Date, to : Date } -> List Item -> Layout
layoutHolding held lanes range items =
    let
        starts =
            weeks range

        ranked =
            rank items
                |> List.map
                    (\( r, item ) ->
                        if Just item.key == held then
                            ( -1, item )

                        else
                            ( r, item )
                    )

        all =
            List.indexedMap (\w start -> placeWeek lanes w start ranked) starts
                |> List.concat

        shown =
            List.filter (\p -> p.lane < lanes) all

        hidden =
            List.filter (\p -> p.lane >= lanes) all

        heads =
            List.foldl
                (\p ( seen, kept ) ->
                    ( Set.insert p.key seen, { p | head = not (Set.member p.key seen) } :: kept )
                )
                ( Set.empty, [] )
                shown
                |> Tuple.second
                |> List.reverse

        more =
            List.indexedMap
                (\w start ->
                    List.range 0 6
                        |> List.filterMap
                            (\d ->
                                case List.filter (\p -> p.week == w && p.first <= d && d <= p.last) hidden of
                                    [] ->
                                        Nothing

                                    some ->
                                        Just { week = w, day = d, date = Date.addDays d start, keys = List.map .key some }
                            )
                )
                starts
                |> List.concat
    in
    { weeks = starts, pieces = heads, more = more }


{-| The keys of the events on each day of a range, by epoch day, in the order of the
layout (the list of a day and its spoken count). A day with none is not in the dict.
-}
byDay : { from : Date, to : Date } -> List Item -> Dict.Dict Int (List String)
byDay range items =
    let
        lo =
            Date.toEpochDay range.from

        hi =
            Date.toEpochDay range.to
    in
    rank items
        |> List.foldr
            (\( _, item ) days ->
                List.range (max lo (Date.toEpochDay item.from)) (min hi (Date.toEpochDay (lastOf item)))
                    |> List.foldl
                        (\d acc -> Dict.update d (\keys -> Just (item.key :: Maybe.withDefault [] keys)) acc)
                        days
            )
            Dict.empty


{-| The items in the order of the layout, with their rank.
-}
rank : List Item -> List ( Int, Item )
rank items =
    items
        |> List.indexedMap Tuple.pair
        |> List.sortBy
            (\( i, item ) ->
                ( ( Date.toEpochDay item.from, Date.toEpochDay item.from - Date.toEpochDay (lastOf item) )
                , ( if item.bar then
                        0

                    else
                        1
                  , item.minute
                  , i
                  )
                )
            )
        |> List.indexedMap (\r ( _, item ) -> ( r, item ))


{-| The last date of an all-day event (`{ from, to }`): a `to` before the `from`
covers the `from` only.
-}
lastDay : { from : Date, to : Date } -> Date
lastDay d =
    if Date.compare d.to d.from == LT then
        d.from

    else
        d.to


{-| A held all-day event (wall minutes of whole days, `end` exclusive) moved by a
number of days, keeping its length.
-}
moveBy : Int -> { a | start : Int, end : Int } -> { a | start : Int, end : Int }
moveBy days place =
    { place | start = place.start + days * 1440, end = place.end + days * 1440 }


{-| A held all-day event with its last day moved by a number of days; `Nothing` when
it would end before it starts (one day is the least).
-}
resizeBy : Int -> { a | start : Int, end : Int } -> Maybe { a | start : Int, end : Int }
resizeBy days place =
    let
        end =
            place.end + days * 1440
    in
    if end - place.start < 1440 then
        Nothing

    else
        Just { place | end = end }


{-| The last date of an item: a `to` before the `from` covers the `from` only.
-}
lastOf : Item -> Date
lastOf item =
    if Date.compare item.to item.from == LT then
        item.from

    else
        item.to


{-| The pieces of one week: clipped to it, by first day and rank, in the first lane
free from their first day.
-}
placeWeek : Int -> Int -> Date -> List ( Int, Item ) -> List Piece
placeWeek lanes w start ranked =
    let
        clip ( r, item ) =
            let
                a =
                    Date.diffDays start item.from

                b =
                    Date.diffDays start (lastOf item)
            in
            if b < 0 || a > 6 then
                Nothing

            else
                Just
                    ( r
                    , { key = item.key
                      , week = w
                      , first = max 0 a
                      , last = min 6 b
                      , lane = 0
                      , head = False
                      , continuesBefore = a < 0
                      , continuesAfter = b > 6
                      }
                    )

        step ( _, piece ) ( ends, placed ) =
            let
                lane =
                    firstFree lanes piece.first 0 ends
            in
            if lane < lanes then
                ( Dict.insert lane piece.last ends, { piece | lane = lane } :: placed )

            else
                -- hidden: behind "+n", and never in the way of the lanes drawn
                ( ends, { piece | lane = lanes } :: placed )
    in
    List.filterMap clip ranked
        -- a held event (rank -1, `layoutHolding`) goes first, into lane 0
        |> List.sortBy
            (\( r, piece ) ->
                if r < 0 then
                    ( -1, -1 )

                else
                    ( piece.first, r )
            )
        |> List.foldl step ( Dict.empty, [] )
        |> Tuple.second
        |> List.reverse


{-| The first lane below `limit` whose last piece ends before `day` (lanes are
numbered from 0; a lane not in the dict is free), else `limit`: hidden.
-}
firstFree : Int -> Int -> Int -> Dict.Dict Int Int -> Int
firstFree limit day lane ends =
    if lane >= limit then
        limit

    else
        case Dict.get lane ends of
            Just end ->
                if end < day then
                    lane

                else
                    firstFree limit day (lane + 1) ends

            Nothing ->
                lane
