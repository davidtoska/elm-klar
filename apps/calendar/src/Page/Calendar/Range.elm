module Page.Calendar.Range exposing
    ( fetchRange
    , newDay
    , shows
    , spanOf
    , step
    , visibleRange
    )

{-| Which dates the calendar page shows and fetches, from its mode, its focus and the
state of the grid. Pure, so the page module keeps to messages and requests.
-}

import Klar.Date as Date exposing (Date)
import Klar.TimeGrid as TimeGrid
import Page.Calendar.Narrow as Narrow
import Route exposing (Mode(..))
import Time


type alias Shown a =
    { a | mode : Mode, focus : Date, grid : TimeGrid.State, weekStart : Int, narrow : Narrow.Model }


{-| The span of a view. Without weekends a week is a work week; a month always has seven days.
A window without room for a week has `columns` days from the shown date.
-}
spanOf : { weekends : Bool, weekStart : Int, columns : Int } -> Mode -> TimeGrid.Span
spanOf { weekends, weekStart, columns } mode =
    let
        first =
            if weekStart == 0 then
                Time.Sun

            else
                Time.Mon
    in
    case mode of
        DayMode ->
            TimeGrid.day

        WorkWeekMode ->
            if columns < 7 then
                TimeGrid.days columns

            else
                TimeGrid.workWeek

        MonthMode ->
            TimeGrid.month first

        _ ->
            if columns < 7 then
                TimeGrid.days columns

            else if weekends then
                TimeGrid.week first

            else
                TimeGrid.workWeek


{-| The focus one period earlier (`-1`) or later (`1`).
-}
step : Int -> Shown a -> Date
step direction model =
    case model.mode of
        DayMode ->
            Date.addDays direction model.focus

        WorkWeekMode ->
            Date.addDays (Narrow.columns model.narrow * direction) model.focus

        WeekMode ->
            Date.addDays (Narrow.columns model.narrow * direction) model.focus

        MonthMode ->
            Date.addMonths direction model.focus

        AgendaMode ->
            Date.addDays (30 * direction) model.focus


{-| The first day of the week a date is in: 0 is Sunday, 1 is Monday.
-}
firstOfWeek : Int -> Date -> Date
firstOfWeek weekStart date =
    Date.addDays -(modBy 7 (Date.weekday date - weekStart)) date


{-| The dates on screen, `to` exclusive: the grid's own range, or the 30 days of
the agenda.
-}
visibleRange : Shown a -> ( Date, Date )
visibleRange model =
    case model.mode of
        AgendaMode ->
            ( model.focus, Date.addDays 30 model.focus )

        _ ->
            let
                range =
                    TimeGrid.visibleRange model.grid
            in
            ( range.from, Date.addDays 1 range.to )


{-| Is a date on screen?
-}
shows : Shown a -> Date -> Bool
shows model date =
    let
        ( from, to ) =
            visibleRange model
    in
    Date.compare date from /= LT && Date.compare date to == LT


{-| The day a new event is proposed on: the day the person stands on. A week that was only paged to
stands on its first day, which nobody chose, so today is proposed when it is in that week.
-}
newDay : Date -> Shown a -> Date
newDay today model =
    let
        ( from, to ) =
            visibleRange model
    in
    if model.mode /= MonthMode && model.focus == from && Date.compare today from /= LT && Date.compare today to == LT then
        today

    else
        model.focus


{-| What is fetched: the six weeks of the month around the period on screen, so
moving a day or a week inside a month asks the server nothing.
-}
fetchRange : Shown a -> ( Date, Date )
fetchRange model =
    let
        ( from, to ) =
            visibleRange model

        monthFirst =
            firstOfWeek model.weekStart (Date.startOfMonth model.focus)
    in
    if model.mode == AgendaMode then
        -- 30 days from the focus: the server answers at most 62 days.
        ( from, to )

    else
        ( minDate from monthFirst, maxDate to (Date.addDays 42 monthFirst) )


minDate : Date -> Date -> Date
minDate a b =
    if Date.compare a b == GT then
        b

    else
        a


maxDate : Date -> Date -> Date
maxDate a b =
    if Date.compare a b == GT then
        a

    else
        b
