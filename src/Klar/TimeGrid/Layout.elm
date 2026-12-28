module Klar.TimeGrid.Layout exposing
    ( Hours, hours, fullDay
    , Timed, Piece, Edge(..), pieces
    , Placed, layout, layoutDay
    , More, limit, limitKeeping
    , Bar, Laned, lanes, laneCount
    )

{-| Where the events of a time grid go: timed events cut into one piece per day
column (at midnight and at the shown hours), laid out in columns per overlap
cluster, and all-day bars in lanes. Pure and not exposed; all times are wall
minutes (`Klar.TimeGrid.Wall`), so a change of the clock is already in them.

Overlaps (the usual layout of calendar day views, and that of the calendar
application's `Occurrence.layoutDay`): the pieces of a day are sorted by (top, longer first, key);
a cluster is a run of pieces that overlap one another directly or through others;
each piece takes the first column that is free at its top; then it widens to the
right over the columns that are free for its whole height. No cascading offsets.

@docs Hours, hours, fullDay
@docs Timed, Piece, Edge, pieces
@docs Placed, layout, layoutDay
@docs More, limit, limitKeeping
@docs Bar, Laned, lanes, laneCount

-}

import Klar.Date as Date exposing (Date)
import Set exposing (Set)



-- HOURS


{-| The shown part of a day, in minutes of the day (`to` exclusive, at most 1440).
-}
type alias Hours =
    { from : Int, to : Int }


{-| Whole hours `{ from = 7, to = 19 }` as minutes; `Nothing` unless
`0 <= from < to <= 24`.
-}
hours : { from : Int, to : Int } -> Maybe Hours
hours h =
    if 0 <= h.from && h.from < h.to && h.to <= 24 then
        Just { from = h.from * 60, to = h.to * 60 }

    else
        Nothing


{-| 00:00 to 24:00.
-}
fullDay : Hours
fullDay =
    { from = 0, to = 1440 }



-- PIECES


{-| A timed event in wall minutes (`Wall.minute` of its start and end), keyed by
the text of its id. An end before the start (possible across a repeated hour) is
taken as the start.
-}
type alias Timed =
    { key : String, start : Int, end : Int }


{-| Where a piece is drawn: inside the shown hours, or as a small mark at the top or
bottom edge for an event wholly outside them.
-}
type Edge
    = Inside
    | Above
    | Below


{-| The part of a timed event in one day column. `day` is the index of the column,
`top` and `bottom` minutes of the day as drawn (at least one slot tall, inside the
shown hours; equal at the edge for a mark). `continuesBefore`/`continuesAfter` say it
was cut at midnight, `cutTop`/`cutBottom` that it was cut at the shown hours
("starts 06:30"). `first` marks the event's first piece, the one the keyboard focuses.
-}
type alias Piece =
    { key : String
    , day : Int
    , top : Int
    , bottom : Int
    , continuesBefore : Bool
    , continuesAfter : Bool
    , cutTop : Bool
    , cutBottom : Bool
    , edge : Edge
    , first : Bool
    }


{-| The pieces of timed events in the shown days (the dates of the columns, in
order), at least `slot` minutes tall. Events in none of the days give nothing. A
zero-length event belongs to the day of its start.
-}
pieces : { hours : Hours, slot : Int, days : List Date } -> List Timed -> List Piece
pieces config events =
    List.concatMap (eventPieces config) events


eventPieces : { hours : Hours, slot : Int, days : List Date } -> Timed -> List Piece
eventPieces config event =
    let
        start =
            event.start

        end =
            max event.start event.end

        inDay i date =
            let
                d =
                    Date.toEpochDay date * 1440

                touches =
                    if start == end then
                        d <= start && start < d + 1440

                    else
                        start < d + 1440 && end > d
            in
            if touches then
                Just
                    (place config.hours
                        config.slot
                        { key = event.key
                        , day = i
                        , top = max start d - d
                        , bottom = min end (d + 1440) - d
                        , continuesBefore = start < d
                        , continuesAfter = end > d + 1440
                        , cutTop = False
                        , cutBottom = False
                        , edge = Inside
                        , first = False
                        }
                    )

            else
                Nothing
    in
    case List.filterMap identity (List.indexedMap inDay config.days) of
        p :: rest ->
            { p | first = True } :: rest

        [] ->
            []


place : Hours -> Int -> Piece -> Piece
place shown slot p =
    let
        zero =
            p.top == p.bottom
    in
    if (zero && p.top < shown.from) || (not zero && p.bottom <= shown.from) then
        { p | top = shown.from, bottom = shown.from, edge = Above }

    else if p.top >= shown.to then
        { p | top = shown.to, bottom = shown.to, edge = Below }

    else
        let
            top =
                max p.top shown.from

            bottom =
                min p.bottom shown.to

            tall =
                max bottom (top + max 1 slot)
        in
        if tall > shown.to then
            { p
                | top = max shown.from (shown.to - max 1 slot)
                , bottom = shown.to
                , cutTop = p.top < shown.from
                , cutBottom = p.bottom > shown.to
            }

        else
            { p
                | top = top
                , bottom = tall
                , cutTop = p.top < shown.from
                , cutBottom = p.bottom > shown.to
            }



-- OVERLAPS


{-| A piece with its place across the day column: it starts in `column` of the
`columns` its cluster needs and covers `span` columns (1 or more).
-}
type alias Placed =
    { piece : Piece, column : Int, span : Int, columns : Int }


{-| The placed pieces of all days, day by day.
-}
layout : List Piece -> List Placed
layout all =
    let
        lastDay =
            List.foldl (\p m -> max m p.day) -1 all
    in
    List.range 0 lastDay
        |> List.concatMap (\d -> layoutDay (List.filter (\p -> p.day == d) all))


{-| The placed pieces of one day column. Marks at the edges are not laid out (one
column of their own).
-}
layoutDay : List Piece -> List Placed
layoutDay dayPieces =
    let
        ( inside, marks ) =
            List.partition (\p -> p.edge == Inside) dayPieces

        sorted =
            List.sortBy (\p -> ( p.top, negate p.bottom, p.key )) inside
    in
    List.concatMap placeCluster (clusters sorted)
        ++ List.map (\p -> { piece = p, column = 0, span = 1, columns = 1 }) marks


clusters : List Piece -> List (List Piece)
clusters sorted =
    let
        step p ( current, currentEnd, done ) =
            if List.isEmpty current || p.top < currentEnd then
                ( p :: current, max currentEnd p.bottom, done )

            else
                ( [ p ], p.bottom, List.reverse current :: done )

        ( last, _, finished ) =
            List.foldl step ( [], 0, [] ) sorted
    in
    List.reverse
        (if List.isEmpty last then
            finished

         else
            List.reverse last :: finished
        )


placeCluster : List Piece -> List Placed
placeCluster cluster =
    let
        step p ( columnEnds, placed ) =
            case firstFree p.top 0 columnEnds of
                Just i ->
                    ( List.indexedMap
                        (\j e ->
                            if j == i then
                                p.bottom

                            else
                                e
                        )
                        columnEnds
                    , ( p, i ) :: placed
                    )

                Nothing ->
                    ( columnEnds ++ [ p.bottom ], ( p, List.length columnEnds ) :: placed )

        ( _, inColumns ) =
            List.foldl step ( [], [] ) cluster
    in
    spanned (List.reverse inColumns)


overlaps : Piece -> Piece -> Bool
overlaps a b =
    a.top < b.bottom && b.top < a.bottom


{-| The pieces of a cluster in their columns, each as wide as the columns to its right are
free for its whole height.
-}
spanned : List ( Piece, Int ) -> List Placed
spanned inColumns =
    let
        columns =
            List.foldl (\( _, c ) most -> max most (c + 1)) 0 inColumns

        freeFor p k =
            List.all (\( q, c ) -> c /= k || not (overlaps p q)) inColumns

        widen p k =
            if k < columns && freeFor p k then
                widen p (k + 1)

            else
                k
    in
    inColumns
        |> List.map
            (\( p, c ) ->
                { piece = p
                , column = c
                , span = widen p (c + 1) - c
                , columns = columns
                }
            )


{-| A "+n" place in a day column: a cluster needed more columns than may be drawn, so
its last drawn column (`column` of `columns`) holds a button from `top` to `bottom`
(minutes of the day) that lists the hidden events (`keys`, by start).
-}
type alias More =
    { day : Int, top : Int, bottom : Int, column : Int, columns : Int, keys : List String }


{-| At most `most` columns per cluster (at least 2). A cluster that needs more keeps
its first `most - 1` columns (events that spanned further are cut to them) and gives
the last column to a `More` of the events it hides. Marks at the edges pass through.
Nothing is dropped: every piece is either in `shown` or in the `keys` of a `More`.
-}
limit : Int -> List Placed -> { shown : List Placed, more : List More }
limit =
    limitKeeping { last = Nothing, first = Set.empty }


{-| `limit`, but the piece of the event `last` (the one with the focus, such as an
event just dropped into a full cluster) is never hidden: when the cap would hide it,
it takes the last drawn column (`most - 2`) over its own time, and the events there
that overlap it go behind the "+n" in its place (events that spanned over that column
are cut before it). The others keep their places, so nothing else moves. The events of
`first` take their columns before the others of a cluster that is over the cap.
-}
limitKeeping : { last : Maybe String, first : Set String } -> Int -> List Placed -> { shown : List Placed, more : List More }
limitKeeping keep most placed =
    let
        cap =
            max 2 most

        ( inside, marks ) =
            List.partition (\pl -> pl.piece.edge == Inside) placed

        days =
            List.foldl (\pl acc -> Set.insert pl.piece.day acc) Set.empty inside
                |> Set.toList

        limitCluster cluster =
            case cluster of
                first :: _ ->
                    if first.columns <= cap then
                        ( cluster, [] )

                    else
                        let
                            ( kept, hidden ) =
                                List.partition (\pl -> pl.column < cap - 1) (placeFirst keep.first cluster)
                                    |> Tuple.mapFirst (List.map (\pl -> { pl | span = min pl.span (cap - 1 - pl.column), columns = cap }))
                                    |> keepFocused keep.last cap
                        in
                        ( kept
                        , [ { day = first.piece.day
                            , top = List.foldl (\pl m -> min m pl.piece.top) 1440 hidden
                            , bottom = List.foldl (\pl m -> max m pl.piece.bottom) 0 hidden
                            , column = cap - 1
                            , columns = cap
                            , keys =
                                hidden
                                    |> List.sortBy (\pl -> ( pl.piece.top, negate pl.piece.bottom, pl.piece.key ))
                                    |> List.map (\pl -> pl.piece.key)
                            }
                          ]
                        )

                [] ->
                    ( [], [] )

        results =
            List.concatMap
                (\d ->
                    List.filter (\pl -> pl.piece.day == d) inside
                        |> placedClusters
                        |> List.map limitCluster
                )
                days
    in
    { shown = List.concatMap Tuple.first results ++ marks
    , more = List.concatMap Tuple.second results
    }


{-| Lays a cluster out again with these events before the others: each piece takes the
first column that is free for its whole height. The cluster as it is when it has none.
-}
placeFirst : Set String -> List Placed -> List Placed
placeFirst first cluster =
    case List.partition (\p -> Set.member p.key first) (List.map .piece cluster) of
        ( [], _ ) ->
            cluster

        ( chosen, others ) ->
            let
                step p placed =
                    ( p, freeColumn p 0 placed ) :: placed

                freeColumn p column placed =
                    if List.any (\( q, c ) -> c == column && overlaps p q) placed then
                        freeColumn p (column + 1) placed

                    else
                        column
            in
            spanned (List.reverse (List.foldl step [] (chosen ++ others)))


{-| Brings the piece of `keep` out of the hidden ones of a capped cluster: it goes to
the last drawn column (`cap - 2`), one column wide; a drawn piece in that column that
overlaps it is hidden instead, and one that spanned over that column is cut before it.
Some piece is always bumped: the focused piece was put past the drawn columns because
each of them was taken at its start.
-}
keepFocused : Maybe String -> Int -> ( List Placed, List Placed ) -> ( List Placed, List Placed )
keepFocused keep cap ( kept, hidden ) =
    case keep |> Maybe.andThen (\k -> List.head (List.filter (\pl -> pl.piece.key == k) hidden)) of
        Just focused ->
            let
                target =
                    cap - 2

                hits pl =
                    overlaps pl.piece focused.piece

                ( bumped, stay ) =
                    List.partition (\pl -> pl.column == target && hits pl) kept

                cut pl =
                    if hits pl && pl.column < target && pl.column + pl.span > target then
                        { pl | span = target - pl.column }

                    else
                        pl
            in
            ( List.map cut stay ++ [ { focused | column = target, span = 1, columns = cap } ]
            , List.filter (\pl -> pl.piece.key /= focused.piece.key) hidden ++ bumped
            )

        Nothing ->
            ( kept, hidden )


{-| The placed pieces of one day in their clusters (runs of transitively overlapping
pieces), the same runs `layoutDay` made.
-}
placedClusters : List Placed -> List (List Placed)
placedClusters dayPlaced =
    let
        sorted =
            List.sortBy (\pl -> ( pl.piece.top, negate pl.piece.bottom, pl.piece.key )) dayPlaced

        step pl ( current, currentEnd, done ) =
            if List.isEmpty current || pl.piece.top < currentEnd then
                ( pl :: current, max currentEnd pl.piece.bottom, done )

            else
                ( [ pl ], pl.piece.bottom, List.reverse current :: done )

        ( last, _, finished ) =
            List.foldl step ( [], 0, [] ) sorted
    in
    List.reverse
        (if List.isEmpty last then
            finished

         else
            List.reverse last :: finished
        )


firstFree : Int -> Int -> List Int -> Maybe Int
firstFree top index ends =
    case ends of
        e :: rest ->
            if e <= top then
                Just index

            else
                firstFree top (index + 1) rest

        [] ->
            Nothing



-- ALL-DAY LANES


{-| A bar in the all-day row: an all-day event, or a timed event of 24 hours or more
(`Wall.allDaySpan`), over the dates `from` to `to` inclusive.
-}
type alias Bar =
    { key : String, from : Date, to : Date }


{-| A bar placed in the shown days: from column `first` to `last` (inclusive) in
`lane` (0 is the top). `continuesBefore`/`continuesAfter` say it goes on outside the
shown days.
-}
type alias Laned =
    { key : String
    , first : Int
    , last : Int
    , lane : Int
    , continuesBefore : Bool
    , continuesAfter : Bool
    }


{-| The bars that touch the shown dates (inclusive), in lanes by first fit: sorted by
(first column, longer first, key), each takes the first lane free from its first
column. A bar whose `to` is before its `from` covers its `from` only.
-}
lanes : { from : Date, to : Date } -> List Bar -> List Laned
lanes shown bars =
    let
        lastColumn =
            Date.diffDays shown.from shown.to

        clip bar =
            let
                a =
                    Date.diffDays shown.from bar.from

                b =
                    max a (Date.diffDays shown.from bar.to)
            in
            if b < 0 || a > lastColumn then
                Nothing

            else
                Just
                    { key = bar.key
                    , first = max 0 a
                    , last = min lastColumn b
                    , lane = 0
                    , continuesBefore = a < 0
                    , continuesAfter = b > lastColumn
                    }

        step bar ( laneEnds, placed ) =
            case firstFree (bar.first - 1) 0 laneEnds of
                Just i ->
                    ( List.indexedMap
                        (\j e ->
                            if j == i then
                                bar.last

                            else
                                e
                        )
                        laneEnds
                    , { bar | lane = i } :: placed
                    )

                Nothing ->
                    ( laneEnds ++ [ bar.last ], { bar | lane = List.length laneEnds } :: placed )
    in
    List.filterMap clip bars
        |> List.sortBy (\b -> ( b.first, b.first - b.last, b.key ))
        |> List.foldl step ( [], [] )
        |> Tuple.second
        |> List.reverse


{-| How many lanes the placed bars use.
-}
laneCount : List Laned -> Int
laneCount laned =
    List.foldl (\l m -> max m (l.lane + 1)) 0 laned
