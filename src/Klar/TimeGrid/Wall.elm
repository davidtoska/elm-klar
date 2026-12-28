module Klar.TimeGrid.Wall exposing
    ( minute, offset, toMoment, exists, repeats
    , dayOf, minuteOfDay, dayStart
    , Change, changes, skipped, repeated
    , slotMoment, slotSize, snapDown, snapNearest
    , isLong, allDaySpan, offsetText
    )

{-| Wall time for the time grid: the clock on the wall in a `Time.Zone`, in whole
minutes counted from 1970-01-01 00:00 of that clock (so `dayOf` and `minuteOfDay`
are plain arithmetic). The grid lays out in wall minutes and converts a slot back to
a moment here. Not exposed.

The rules, the same as `Klar.DateTimePicker.toPosix` and `Klar.Date.toPosix` where they
overlap:

  - A wall time that happens twice (the hour the clock is put back) is the first pass.
  - A wall time that does not exist (the hour the clock is put forward) moves forward to
    the first wall time that exists after it (the end of the gap). This is what
    `Date.toPosix` does for a skipped midnight; it differs from RFC 5545 (which moves by
    the length of the gap) because a grid row has no meaning inside the gap.

The zone is only as good as the application gives it: a zone without eras (`Time.here`)
has no changes, and every function here then sees one fixed offset.

@docs minute, offset, toMoment, exists, repeats
@docs dayOf, minuteOfDay, dayStart
@docs Change, changes, skipped, repeated
@docs slotMoment, slotSize, snapDown, snapNearest
@docs isLong, allDaySpan, offsetText

-}

import Klar.Date as Date exposing (Date)
import Time



-- MOMENT <-> WALL


{-| The wall minute of a moment: seconds and milliseconds are dropped.
-}
minute : Time.Zone -> Time.Posix -> Int
minute zone posix =
    Date.toEpochDay (Date.fromPosix zone posix)
        * 1440
        + Time.toHour zone posix
        * 60
        + Time.toMinute zone posix


{-| The offset of the zone from UTC at a moment, in minutes (120 for UTC+2).
-}
offset : Time.Zone -> Time.Posix -> Int
offset zone posix =
    minute zone posix - posixMinute posix


posixMinute : Time.Posix -> Int
posixMinute posix =
    floorDiv (Time.posixToMillis posix) 60000


offsetAtMinute : Time.Zone -> Int -> Int
offsetAtMinute zone m =
    offset zone (fromMinute m)


fromMinute : Int -> Time.Posix
fromMinute m =
    Time.millisToPosix (m * 60000)


{-| The moments (as UTC minutes) whose wall minute is the given one, earliest
first: one normally, two in a repeated hour, none in a skipped hour.
-}
candidates : Time.Zone -> Int -> List Int
candidates zone wall =
    let
        -- The offsets a day either side (a change of the clock is rarer than once
        -- a day): in an overlap both give the wall time, in a gap neither.
        before =
            wall - offsetAtMinute zone (wall - 1440)

        after =
            wall - offsetAtMinute zone (wall + 1440)
    in
    [ before, after ]
        |> List.filter (\m -> minute zone (fromMinute m) == wall)
        |> List.sort
        |> dedupe


dedupe : List Int -> List Int
dedupe list =
    case list of
        a :: b :: rest ->
            if a == b then
                dedupe (b :: rest)

            else
                a :: dedupe (b :: rest)

        _ ->
            list


{-| The moment of a wall minute: the first pass of a repeated time, and the first
wall time that exists for a skipped one.
-}
toMoment : Time.Zone -> Int -> Time.Posix
toMoment zone wall =
    case candidates zone wall of
        m :: _ ->
            fromMinute m

        [] ->
            -- In a gap: the first wall time after it is the gap's end, the
            -- moment of the change itself.
            let
                gap =
                    changes zone (wall - 2880) (wall + 2880)
                        |> List.filter (\c -> c.from < c.to && c.from <= wall && wall < c.to)
                        |> List.head
            in
            case gap of
                Just c ->
                    fromMinute c.at

                Nothing ->
                    fromMinute (wall - offsetAtMinute zone (wall - 1440))


{-| Whether a wall minute exists in the zone (false inside a skipped hour).
-}
exists : Time.Zone -> Int -> Bool
exists zone wall =
    not (List.isEmpty (candidates zone wall))


{-| Whether a wall minute happens twice (inside a repeated hour). A label of such a
time carries its offset.
-}
repeats : Time.Zone -> Int -> Bool
repeats zone wall =
    List.length (candidates zone wall) > 1



-- DAYS


{-| The date of a wall minute.
-}
dayOf : Int -> Date
dayOf wall =
    Date.fromEpochDay (floorDiv wall 1440)


{-| The minute of the day of a wall minute, 0 to 1439.
-}
minuteOfDay : Int -> Int
minuteOfDay wall =
    modBy 1440 wall


{-| The wall minute of 00:00 on a date.
-}
dayStart : Date -> Int
dayStart date =
    Date.toEpochDay date * 1440



-- CHANGES OF THE CLOCK


{-| A change of the clock: at the UTC minute `at`, the wall clock jumps from `from`
to `to` (wall minutes). `from < to` is a skipped stretch `[from, to)`; `to < from`
is a repeated stretch `[to, from)`.
-}
type alias Change =
    { at : Int, from : Int, to : Int }


{-| The changes of the clock between two UTC minutes, in order. Two changes that
cancel out inside one search step of a day are not seen (no zone does that).
-}
changes : Time.Zone -> Int -> Int -> List Change
changes zone lo hi =
    let
        search a offA b offB =
            if offA == offB then
                []

            else if b - a <= 1 then
                [ { at = b, from = b + offA, to = b + offB } ]

            else
                let
                    mid =
                        a + (b - a) // 2

                    offMid =
                        offsetAtMinute zone mid
                in
                search a offA mid offMid ++ search mid offMid b offB

        steps =
            List.range 0 ((hi - lo) // 1440)
                |> List.map (\i -> min hi (lo + i * 1440))
                |> (\l -> l ++ [ hi ])
                |> dedupe

        pairs list =
            case list of
                a :: b :: rest ->
                    search a (offsetAtMinute zone a) b (offsetAtMinute zone b) ++ pairs (b :: rest)

                _ ->
                    []
    in
    pairs steps


{-| The stretches of a date's wall clock that do not exist, as minutes of the day
`{ from, to }` (`to` exclusive, at most 1440): `[ { from = 120, to = 180 } ]` on the
morning the clock goes from 02:00 to 03:00.
-}
skipped : Time.Zone -> Date -> List { from : Int, to : Int }
skipped zone date =
    stretches zone date (\c -> c.from < c.to) (\c -> { from = c.from, to = c.to })


{-| The stretches of a date's wall clock that happen twice, as minutes of the day
`{ from, to }` (`to` exclusive): `[ { from = 120, to = 180 } ]` on the night the clock
goes from 03:00 back to 02:00.
-}
repeated : Time.Zone -> Date -> List { from : Int, to : Int }
repeated zone date =
    stretches zone date (\c -> c.to < c.from) (\c -> { from = c.to, to = c.from })


stretches : Time.Zone -> Date -> (Change -> Bool) -> (Change -> { from : Int, to : Int }) -> List { from : Int, to : Int }
stretches zone date keep toRange =
    let
        start =
            dayStart date

        end =
            start + 1440
    in
    changes zone (start - 2880) (end + 2880)
        |> List.filter keep
        |> List.map toRange
        |> List.filter (\r -> r.from < end && r.to > start)
        |> List.map (\r -> { from = max r.from start - start, to = min r.to end - start })



-- SLOTS


{-| The moment of a minute of the day on a date (1440 is the next midnight), with
the rules of `toMoment`.
-}
slotMoment : Time.Zone -> Date -> Int -> Time.Posix
slotMoment zone date minuteOfTheDay =
    toMoment zone (dayStart date + minuteOfTheDay)


{-| The slot length in minutes: 5, 10, 15, 20, 30 or 60, `Nothing` for anything else
(the grid then draws 30 and a visible developer warning).
-}
slotSize : Int -> Maybe Int
slotSize n =
    if List.member n [ 5, 10, 15, 20, 30, 60 ] then
        Just n

    else
        Nothing


{-| The start of the slot that holds a minute (the slot a pointer is over).
-}
snapDown : Int -> Int -> Int
snapDown slot m =
    floorDiv m (max 1 slot) * max 1 slot


{-| The slot boundary nearest a minute, halves up (where a dragged edge lands).
-}
snapNearest : Int -> Int -> Int
snapNearest slot m =
    let
        s =
            max 1 slot
    in
    floorDiv (m + s // 2) s * s



-- ALL-DAY


{-| Whether a timed event goes in the all-day row: it lasts 24 hours or more (true
time, so a 24-hour event across a change of the clock counts).
-}
isLong : Time.Posix -> Time.Posix -> Bool
isLong start end =
    Time.posixToMillis end - Time.posixToMillis start >= 86400000


{-| The dates a long timed event covers in the zone, inclusive: an end at exactly
midnight does not cover the day it opens.
-}
allDaySpan : Time.Zone -> Time.Posix -> Time.Posix -> { from : Date, to : Date }
allDaySpan zone start end =
    let
        from =
            Date.fromPosix zone start

        last =
            Date.fromPosix zone (Time.millisToPosix (Time.posixToMillis end - 1))
    in
    { from = from
    , to =
        if Date.compare last from == LT then
            from

        else
            last
    }



-- TEXT


{-| The offset as people read it: `UTC`, `UTC+2`, `UTC-3`, `UTC+5:30`.
-}
offsetText : Int -> String
offsetText minutes =
    if minutes == 0 then
        "UTC"

    else
        let
            a =
                abs minutes

            sign =
                if minutes < 0 then
                    "-"

                else
                    "+"

            rest =
                modBy 60 a
        in
        "UTC"
            ++ sign
            ++ String.fromInt (a // 60)
            ++ (if rest == 0 then
                    ""

                else if rest < 10 then
                    ":0" ++ String.fromInt rest

                else
                    ":" ++ String.fromInt rest
               )


floorDiv : Int -> Int -> Int
floorDiv a b =
    if a >= 0 then
        a // b

    else
        -((-a + b - 1) // b)
