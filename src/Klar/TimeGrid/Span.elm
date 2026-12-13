module Klar.TimeGrid.Span exposing
    ( Span, day, days, workWeek, week
    , range, dates, count, next, previous
    , weekdayNumber
    )

{-| The days a time grid shows: a span (one day, a number of days, the work week, a
week from a given first weekday) around the date it shows. Not exposed;
`Klar.TimeGrid` re-exports `Span` as an opaque type.

`range` depends only on the span and the shown date, never on the view's settings,
so an application can compare `visibleRange` before and after `update` to fetch.

@docs Span, day, days, workWeek, week
@docs range, dates, count, next, previous
@docs weekdayNumber

-}

import Klar.Date as Date exposing (Date)
import Time


{-| What a grid shows. `Days n` starts at the shown date; the weeks hold it.
-}
type Span
    = Days Int
    | WorkWeek
    | Week Int


{-| One day: the shown date.
-}
day : Span
day =
    Days 1


{-| A number of days from the shown date, 1 to 14 (a number outside is held to it).
-}
days : Int -> Span
days n =
    Days (clamp 1 14 n)


{-| Monday to Friday of the week that holds the shown date.
-}
workWeek : Span
workWeek =
    WorkWeek


{-| Seven days from the given weekday, holding the shown date.
-}
week : Time.Weekday -> Span
week first =
    Week (weekdayNumber first)


{-| 1 (Monday) to 7 (Sunday), as `Date.weekday` counts.
-}
weekdayNumber : Time.Weekday -> Int
weekdayNumber w =
    case w of
        Time.Mon ->
            1

        Time.Tue ->
            2

        Time.Wed ->
            3

        Time.Thu ->
            4

        Time.Fri ->
            5

        Time.Sat ->
            6

        Time.Sun ->
            7


{-| How many days the span shows.
-}
count : Span -> Int
count span =
    case span of
        Days n ->
            n

        WorkWeek ->
            5

        Week _ ->
            7


{-| The first and last date shown (inclusive).
-}
range : Span -> Date -> { from : Date, to : Date }
range span shown =
    let
        from =
            case span of
                Days _ ->
                    shown

                WorkWeek ->
                    Date.startOfWeek 1 shown

                Week first ->
                    Date.startOfWeek first shown
    in
    { from = from, to = Date.addDays (count span - 1) from }


{-| The dates shown, in order: one column each.
-}
dates : Span -> Date -> List Date
dates span shown =
    let
        from =
            (range span shown).from
    in
    List.map (\i -> Date.addDays i from) (List.range 0 (count span - 1))


{-| The shown date one period later (PageDown): by the number of days for `days`,
by a week for the weeks.
-}
next : Span -> Date -> Date
next span shown =
    Date.addDays (step span) shown


{-| The shown date one period earlier (PageUp).
-}
previous : Span -> Date -> Date
previous span shown =
    Date.addDays (negate (step span)) shown


step : Span -> Int
step span =
    case span of
        Days n ->
            n

        WorkWeek ->
            7

        Week _ ->
            7
