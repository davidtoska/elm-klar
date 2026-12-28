module Klar.Chart.TimeAxis exposing
    ( Layout
    , Tick
    , TimeTick
    , Unit(..)
    , clockStep
    , layout
    , layoutOf
    , median
    , secondsOf
    , tickSets
    , ticks
    , timeTickSets
    , timeTicks
    , unitOf
    )

{-| A real time axis for charts that are given `dates` or `times`: pure, with no HTML.

A chart that spaces its points by index hides missing days. This module turns a list of
dates (or of moments, see `timeTicks`) into what a chart needs to space them by time:

  - `layout` sorts the dates (the input may be unsorted), says where each one sits between
    the first and the last (0 to 1), whether the dates are evenly spaced (then the caller
    keeps the old layout by index), and where the holes are (a step bigger than 1.5 times
    the typical step).
  - `ticks` picks a nice unit (day, week, month, quarter or year) for the span and a wanted
    maximum number of ticks, and returns ticks aligned to the unit, each with its position
    (0 to 1) and a label in the locale.

Positions are fractions: multiply by 100 for a percentage. A single date sits at 0.5.

Moments (`times`) are laid out in whole seconds since the epoch (`secondsOf`, `layoutOf`):
about 1.8e9, past the 32 bits of `//`, so this module never divides them with `//`, only
adds, subtracts and divides as floats.

-}

import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)
import Time


{-| The order and the spacing of a list of dates.

  - `order`: for each place in the sorted dates, the index of that date in the input
    (`order = [ 2, 0, 1 ]` means the third input date comes first). Equal dates keep their
    input order.
  - `rank`: the inverse, for each input index its place in the sorted dates.
  - `days`: the sorted values: epoch days for dates, seconds for moments (`layoutOf`).
  - `positions`: the position (0 to 1) of each sorted date between the first and the last.
  - `even`: every step between neighbours is the same, and not zero (a single date or two
    dates count as even).
  - `gaps`: pairs of sorted places `( before, after )` where the step is more than 1.5
    times the typical (median) step.

-}
type alias Layout =
    { order : List Int
    , rank : List Int
    , days : List Int
    , positions : List Float
    , even : Bool
    , gaps : List ( Int, Int )
    }


{-| One tick on the axis. `major` marks the ticks that deserve more weight (January in month
and quarter mode, every tick in year mode, the first of a month in day and week mode).
-}
type alias Tick =
    { date : Date
    , day : Int
    , position : Float
    , label : String
    , major : Bool
    }


{-| The unit of the ticks.
-}
type Unit
    = Day
    | Week
    | Month
    | Quarter
    | Year


{-| Sort, position and inspect a list of dates.
-}
layout : List Date -> Layout
layout dates =
    layoutOf (List.map Date.toEpochDay dates)


{-| Sort, position and inspect a list of whole numbers on one scale: the epoch days of
`layout`, or the seconds of moments (`secondsOf`).
-}
layoutOf : List Int -> Layout
layoutOf values =
    let
        sorted =
            values
                |> List.indexedMap (\i d -> ( d, i ))
                |> List.sortBy Tuple.first

        days =
            List.map Tuple.first sorted

        order =
            List.map Tuple.second sorted

        rank =
            order
                |> List.indexedMap (\place i -> ( i, place ))
                |> List.sortBy Tuple.first
                |> List.map Tuple.second

        steps =
            List.map2 (-) (List.drop 1 days) days

        first =
            List.head days |> Maybe.withDefault 0

        last =
            List.reverse days |> List.head |> Maybe.withDefault 0

        span =
            last - first

        positions =
            if span <= 0 then
                List.map (\_ -> 0.5) days

            else
                List.map (\d -> toFloat (d - first) / toFloat span) days

        typical =
            median (List.filter (\s -> s > 0) steps)

        even =
            case steps of
                [] ->
                    True

                s :: rest ->
                    s > 0 && List.all (\x -> x == s) rest

        gaps =
            steps
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, s ) -> toFloat s > 1.5 * typical)
                |> List.map (\( i, _ ) -> ( i, i + 1 ))
    in
    { order = order
    , rank = rank
    , days = days
    , positions = positions
    , even = even
    , gaps =
        if typical <= 0 then
            []

        else
            gaps
    }


{-| The median of some whole numbers, 0 for none.
-}
median : List Int -> Float
median values =
    let
        sorted =
            List.sort values

        n =
            List.length sorted
    in
    if n == 0 then
        0

    else if modBy 2 n == 1 then
        List.drop (n // 2) sorted |> List.head |> Maybe.withDefault 0 |> toFloat

    else
        case List.drop (n // 2 - 1) sorted of
            a :: b :: _ ->
                toFloat (a + b) / 2

            _ ->
                0


{-| Ticks for the span of some dates, at most `wanted` (at least 1 is assumed). The unit is
the smallest of day, week (Monday), month, quarter and year that fits in `wanted` ticks;
beyond that the year step grows (2, 5, 10, 20, 50 ... years). Ticks lie inside the span of
the data. One date (or all equal) gives one tick at 0.5.
-}
ticks : Locale -> Int -> List Date -> List Tick
ticks locale wanted dates =
    case List.map Date.toEpochDay dates of
        [] ->
            []

        epochDays ->
            let
                first =
                    List.minimum epochDays |> Maybe.withDefault 0

                last =
                    List.maximum epochDays |> Maybe.withDefault 0

                limit =
                    max 1 wanted
            in
            if last <= first then
                [ makeTick locale Day first first last ]

            else
                case pick limit first last of
                    Just ( unit, found ) ->
                        List.map (makeTick locale unit first last) found

                    Nothing ->
                        [ makeTick locale Day first first last ]


{-| Sets of ticks for the same dates, the fullest first, for an axis that picks one by its
width: the ticks of `ticks`, then those of the next coarser units (days, weeks, months ...),
and between them every second and every third tick of a unit (every second day).
-}
tickSets : Locale -> Int -> List Date -> List (List Tick)
tickSets locale wanted dates =
    (coarser (\limit -> ticks locale limit dates) wanted
        |> List.concatMap thinned
    )
        ++ sparse wanted (ticks locale wanted dates) (\() -> ticks locale (3 * max 1 wanted) dates)
        |> fullestFirst


{-| Two weeks have 14 days, too many for 12 ticks, and only one or two Mondays: when a unit
leaves two ticks or fewer, every second or third tick of the finer unit is offered too.
-}
sparse : Int -> List a -> (() -> List { b | major : Bool, day : Int }) -> List (List { b | major : Bool, day : Int })
sparse wanted found finer =
    if List.length found > 2 then
        []

    else
        finer ()
            |> thinned
            |> List.filter (\set -> List.length set > List.length found && List.length set <= wanted)


{-| The ticks at a limit and at every smaller limit that gives fewer of them.
-}
coarser : (Int -> List a) -> Int -> List (List a)
coarser at limit =
    let
        found =
            at limit

        count =
            List.length found
    in
    if count <= 1 then
        [ found ]

    else
        found :: coarser at (min limit count - 1)


{-| A set of whole-day ticks, and every second and third of them, counted from the first
major tick. The thinned set of months, quarters or years is left out when it would skip a
major tick (a January); days and weeks may skip the first of a month.
-}
thinned : List { a | major : Bool, day : Int } -> List (List { a | major : Bool, day : Int })
thinned set =
    let
        indexed =
            List.indexedMap Tuple.pair set

        anchor =
            indexed |> List.filter (Tuple.second >> .major) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0

        shortSteps =
            case set of
                a :: b :: _ ->
                    b.day - a.day <= 7

                _ ->
                    False

        every k =
            List.partition (\( i, _ ) -> modBy k (i - anchor) == 0) indexed
    in
    set
        :: ([ 2, 3 ]
                |> List.map every
                |> List.filter (\( kept, left ) -> List.length kept > 1 && (shortSteps || not (List.any (Tuple.second >> .major) left)))
                |> List.map (Tuple.first >> List.map Tuple.second)
           )


fullestFirst : List (List a) -> List (List a)
fullestFirst sets =
    List.sortBy (\set -> negate (List.length set)) sets


{-| The unit the ticks of these dates would use, for a caller that wants to style them.
-}
unitOf : Int -> List Date -> Unit
unitOf wanted dates =
    case List.map Date.toEpochDay dates of
        [] ->
            Day

        epochDays ->
            let
                first =
                    List.minimum epochDays |> Maybe.withDefault 0

                last =
                    List.maximum epochDays |> Maybe.withDefault 0
            in
            pick (max 1 wanted) first last |> Maybe.map Tuple.first |> Maybe.withDefault Day


pick : Int -> Int -> Int -> Maybe ( Unit, List Int )
pick limit first last =
    let
        fits found =
            not (List.isEmpty found) && List.length found <= limit

        candidates =
            [ ( Day, daysBetween first last )
            , ( Week, weekTicks first last )
            , ( Month, monthTicks 1 first last )
            , ( Quarter, monthTicks 3 first last )
            , ( Year, yearTicks 1 first last )
            ]

        yearSteps =
            [ 2, 5, 10, 20, 50, 100, 200, 500, 1000 ]
    in
    case List.filter (\( _, found ) -> fits found) candidates of
        hit :: _ ->
            Just hit

        [] ->
            yearSteps
                |> List.map (\step -> ( Year, yearTicks step first last ))
                |> List.filter (\( _, found ) -> fits found)
                |> List.head


daysBetween : Int -> Int -> List Int
daysBetween first last =
    -- guard the size: more than 4000 days can never fit a sensible wanted count
    if last - first > 4000 then
        []

    else
        List.range first last


weekTicks : Int -> Int -> List Int
weekTicks first last =
    let
        monday =
            Date.fromEpochDay first |> Date.startOfWeek 1 |> Date.toEpochDay

        start =
            if monday < first then
                monday + 7

            else
                monday
    in
    if last - first > 7 * 4000 then
        []

    else
        List.range 0 ((last - start) // 7)
            |> List.map (\i -> start + 7 * i)
            |> List.filter (\d -> d >= first && d <= last)


monthTicks : Int -> Int -> Int -> List Int
monthTicks step first last =
    let
        firstDate =
            Date.fromEpochDay first

        base =
            if step == 3 then
                Date.startOfQuarter firstDate

            else
                Date.startOfMonth firstDate

        count =
            (last - first) // (28 * step) + 2
    in
    if last - first > 366 * 400 then
        []

    else
        List.range 0 count
            |> List.map (\i -> Date.addMonths (i * step) base |> Date.toEpochDay)
            |> List.filter (\d -> d >= first && d <= last)


yearTicks : Int -> Int -> Int -> List Int
yearTicks step first last =
    let
        firstYear =
            Date.year (Date.fromEpochDay first)

        lastYear =
            Date.year (Date.fromEpochDay last)

        start =
            ((firstYear + step - 1) // step) * step
    in
    List.range 0 ((lastYear - start) // step + 1)
        |> List.map (\i -> start + i * step)
        |> List.filter (\y -> y <= lastYear)
        |> List.filterMap (\y -> Date.fromParts y 1 1 |> Maybe.map Date.toEpochDay)
        |> List.filter (\d -> d >= first && d <= last)


makeTick : Locale -> Unit -> Int -> Int -> Int -> Tick
makeTick locale unit first last day =
    let
        date =
            Date.fromEpochDay day

        january =
            Date.month date == 1

        position =
            if last <= first then
                0.5

            else
                toFloat (day - first) / toFloat (last - first)
    in
    case unit of
        Day ->
            { date = date, day = day, position = position, label = Format.dateShort locale date, major = Date.day date == 1 }

        Week ->
            { date = date, day = day, position = position, label = Format.dateShort locale date, major = Date.day date == 1 }

        Month ->
            { date = date
            , day = day
            , position = position
            , label =
                if january then
                    String.fromInt (Date.year date)

                else
                    Locale.monthShort locale (Date.month date)
            , major = january
            }

        Quarter ->
            { date = date
            , day = day
            , position = position
            , label =
                if january then
                    String.fromInt (Date.year date)

                else
                    Locale.monthShort locale (Date.month date)
            , major = january
            }

        Year ->
            { date = date, day = day, position = position, label = String.fromInt (Date.year date), major = True }



-- MOMENTS


{-| One tick on an axis of moments: the moment (in seconds, see `secondsOf`, and as a
`Time.Posix`), its label (`14:30`, or the short date at midnight) and whether it deserves
more weight (midnight; for ticks of whole days or longer, what `ticks` calls major).
-}
type alias TimeTick =
    { second : Int
    , posix : Time.Posix
    , label : String
    , major : Bool
    }


{-| The whole seconds since the epoch of a moment, rounded down.
-}
secondsOf : Time.Posix -> Int
secondsOf posix =
    floor (toFloat (Time.posixToMillis posix) / 1000)


{-| The steps of clock ticks, in minutes: 1, 5, 15, 30 minutes and 1, 2, 3, 6, 12 hours.
Each divides a day, so a step aligned to the epoch of the wall clock is aligned to midnight.
-}
clockSteps : List Int
clockSteps =
    [ 1, 5, 15, 30, 60, 120, 180, 360, 720 ]


{-| Ticks for the span of some moments, at most `wanted` (at least 1 is assumed), on the
wall clock of `zone`. The step is the smallest of 1, 5, 15 and 30 minutes and 1, 2, 3, 6
and 12 hours that fits in `wanted` ticks, aligned to the clock (a 15-minute step ticks at :00,
:15, :30 and :45, a 3-hour step at 00:00, 03:00 ...). When none fits, the ticks are those
of `ticks` for the days the moments cover (day, week, month, quarter, year), at local
midnight. A clock tick at midnight is labelled with its date (`15 Dec`) and is major; the
others are labelled with their time (`14:30`). Ticks lie inside the span. One moment (or
all equal) gives one tick.
-}
timeTicks : Locale -> Time.Zone -> Int -> List Time.Posix -> List TimeTick
timeTicks locale zone wanted moments =
    case List.map secondsOf moments of
        [] ->
            []

        seconds ->
            let
                first =
                    List.minimum seconds |> Maybe.withDefault 0

                last =
                    List.maximum seconds |> Maybe.withDefault 0

                limit =
                    max 1 wanted
            in
            if last <= first then
                [ clockTick locale zone first ]

            else
                case pickClock limit zone first last of
                    Just ( _, found ) ->
                        List.map (clockTick locale zone) found

                    Nothing ->
                        case dayTicks locale zone limit first last of
                            [] ->
                                [ clockTick locale zone first ]

                            found ->
                                found


{-| Sets of ticks for the same moments, the fullest first (see `tickSets`): `timeTicks`,
then those of the next coarser steps of the clock, then whole days and longer.
-}
timeTickSets : Locale -> Time.Zone -> Int -> List Time.Posix -> List (List TimeTick)
timeTickSets locale zone wanted moments =
    let
        whole tick =
            { second = tick.second
            , posix = tick.posix
            , label = tick.label
            , major = tick.major
            , day = Date.toEpochDay (Date.fromPosix zone tick.posix)
            }

        plain tick =
            { second = tick.second, posix = tick.posix, label = tick.label, major = tick.major }

        seconds =
            List.map secondsOf moments

        -- the days, at three times the limit
        finerDays =
            Maybe.map2 (dayTicks locale zone (3 * max 1 wanted)) (List.minimum seconds) (List.maximum seconds)
                |> Maybe.withDefault []
                |> List.map whole

        allMidnight =
            List.all (\tick -> Time.toHour zone tick.posix == 0 && Time.toMinute zone tick.posix == 0)
    in
    coarser (\limit -> timeTicks locale zone limit moments) wanted
        |> List.concatMap
            (\set ->
                if allMidnight set then
                    -- whole days or longer
                    List.map whole set |> thinned |> List.map (List.map plain)

                else
                    [ set ]
            )
        |> (\sets -> sets ++ List.map (List.map plain) (sparse wanted (timeTicks locale zone wanted moments) (\() -> finerDays)))
        |> fullestFirst


{-| The clock step in minutes that `timeTicks` would use for these moments, or `Nothing`
when its ticks are whole days or longer (or there is one moment).
-}
clockStep : Time.Zone -> Int -> List Time.Posix -> Maybe Int
clockStep zone wanted moments =
    let
        seconds =
            List.map secondsOf moments

        first =
            List.minimum seconds |> Maybe.withDefault 0

        last =
            List.maximum seconds |> Maybe.withDefault 0
    in
    if last <= first then
        Nothing

    else
        pickClock (max 1 wanted) zone first last |> Maybe.map Tuple.first


pickClock : Int -> Time.Zone -> Int -> Int -> Maybe ( Int, List Int )
pickClock limit zone first last =
    clockSteps
        |> List.filterMap
            (\step ->
                let
                    found =
                        clockTicks limit zone step first last
                in
                if not (List.isEmpty found) && List.length found <= limit then
                    Just ( step, found )

                else
                    Nothing
            )
        |> List.head


{-| The moments (in seconds) between `first` and `last` where the wall clock of `zone`
shows a multiple of `step` minutes. A span with far more steps than `limit` gives none,
so a 1-minute step is never counted out over a week. Each wall time is turned back into
a moment with the offset at that moment, so ticks stay on the clock when the clock jumps
forward (the hour that does not exist has no ticks). When the clock falls back, a wall
time in the repeated hour maps to its first occurrence only: the ticks of the second pass
through that hour are missing (a hole of up to two ticks at hourly steps). Every tick that
is drawn is at its true moment and labelled with its true wall time. `Time.here` has no
rules of summer time, so this only matters for a zone built with `Time.customZone` eras.
-}
clockTicks : Int -> Time.Zone -> Int -> Int -> Int -> List Int
clockTicks limit zone step first last =
    let
        stepSeconds =
            step * 60

        steps =
            toFloat (last - first) / toFloat stepSeconds
    in
    if steps > toFloat limit + 1 then
        []

    else
        let
            offset =
                offsetAt zone first

            localFirst =
                first + offset

            rest =
                modBy stepSeconds localFirst

            start =
                if rest == 0 then
                    localFirst

                else
                    localFirst - rest + stepSeconds

            -- one hour more, for a clock that falls back inside the span
            count =
                floor steps + 2 + ceiling (3600 / toFloat stepSeconds)
        in
        List.range 0 count
            |> List.map
                (\i ->
                    let
                        wall =
                            start + i * stepSeconds
                    in
                    wall - offsetAt zone (wall - offset)
                )
            |> List.filter (\s -> s >= first && s <= last)
            |> unique


unique : List Int -> List Int
unique values =
    List.foldr
        (\v kept ->
            case kept of
                k :: _ ->
                    if k == v then
                        kept

                    else
                        v :: kept

                [] ->
                    [ v ]
        )
        []
        (List.sort values)


{-| How many seconds the wall clock of `zone` is ahead of UTC at a moment.
-}
offsetAt : Time.Zone -> Int -> Int
offsetAt zone second =
    let
        posix =
            Time.millisToPosix (second * 1000)

        wall =
            Date.toEpochDay (Date.fromPosix zone posix)
                * 86400
                + Time.toHour zone posix
                * 3600
                + Time.toMinute zone posix
                * 60
                + Time.toSecond zone posix
    in
    wall - second


clockTick : Locale -> Time.Zone -> Int -> TimeTick
clockTick locale zone second =
    let
        posix =
            Time.millisToPosix (second * 1000)

        midnight =
            Time.toHour zone posix == 0 && Time.toMinute zone posix == 0
    in
    { second = second
    , posix = posix
    , label =
        if midnight then
            Format.dateShort locale (Date.fromPosix zone posix)

        else
            Format.time zone posix
    , major = midnight
    }


dayTicks : Locale -> Time.Zone -> Int -> Int -> Int -> List TimeTick
dayTicks locale zone limit first last =
    let
        dateOf second =
            Date.fromPosix zone (Time.millisToPosix (second * 1000))
    in
    ticks locale limit [ dateOf first, dateOf last ]
        |> List.map
            (\tick ->
                let
                    posix =
                        Date.toPosix zone tick.date
                in
                { second = secondsOf posix, posix = posix, label = tick.label, major = tick.major }
            )
        |> List.filter (\tick -> tick.second >= first && tick.second <= last)
