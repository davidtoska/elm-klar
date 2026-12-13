module Klar.TimeGrid.Span exposing
    ( Span, day, days, workWeek, week, month
    , range, dates, count, next, previous, isMonth
    , weekdayNumber
    )

{-| The days a time grid shows: a span (one day, a number of days, the work week, a
week from a given first weekday, the weeks of a month) around the date it shows. Not
exposed; `Klar.TimeGrid` re-exports `Span` as an opaque type.

`range` depends only on the span and the shown date, never on the view's settings,
so an application can compare `visibleRange` before and after `update` to fetch.

@docs Span, day, days, workWeek, week, month
@docs range, dates, count, next, previous, isMonth
@docs weekdayNumber

-}

import Klar.Date as Date exposing (Date)
import Time


{-| What a grid shows. `Days n` starts at the shown date; the weeks hold it; `Month`
is the whole weeks (from the given weekday) that hold the shown date's month.
-}
type Span
    = Days Int
    | WorkWeek
    | Week Int
    | Month Int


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


{-| The whole weeks, from the given weekday, that hold the shown date's month: four
to six weeks.
-}
month : Time.Weekday -> Span
month first =
    Month (weekdayNumber first)


{-| Whether the span is a month (drawn as a month of days, not as hours).
-}
isMonth : Span -> Bool
isMonth span =
    case span of
        Month _ ->
            True

        _ ->
            False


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


{-| How many days the span shows; for a month, the most it can show (six weeks):
`range` gives the days of a given month.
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

        Month _ ->
            42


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

                Month first ->
                    Date.startOfWeek first (Date.startOfMonth shown)
    in
    case span of
        Month first ->
            { from = from, to = Date.endOfWeek first (Date.endOfMonth shown) }

        _ ->
            { from = from, to = Date.addDays (count span - 1) from }


{-| The dates shown, in order: one column each (for a month, every day of its weeks).
-}
dates : Span -> Date -> List Date
dates span shown =
    let
        shownRange =
            range span shown
    in
    List.map (\i -> Date.addDays i shownRange.from) (List.range 0 (Date.diffDays shownRange.from shownRange.to))


{-| The shown date one period later (PageDown): by the number of days for `days`,
by a week for the weeks, by a month for the month (the day held to its end).
-}
next : Span -> Date -> Date
next span shown =
    case span of
        Month _ ->
            Date.addMonths 1 shown

        _ ->
            Date.addDays (step span) shown


{-| The shown date one period earlier (PageUp).
-}
previous : Span -> Date -> Date
previous span shown =
    case span of
        Month _ ->
            Date.addMonths -1 shown

        _ ->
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

        Month _ ->
            0
