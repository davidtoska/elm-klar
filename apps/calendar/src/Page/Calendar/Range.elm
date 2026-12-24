module Page.Calendar.Range exposing
    ( fetchRange
    , spanOf
    , step
    , visibleRange
    )

{-| Which dates the calendar page shows and fetches, from its mode, its focus and the
state of the grid. Pure, so the page module keeps to messages and requests.
-}

import Klar.Date as Date exposing (Date)
import Klar.TimeGrid as TimeGrid
import Route exposing (Mode(..))
import Time


type alias Shown a =
    { a | mode : Mode, focus : Date, grid : TimeGrid.State }


{-| The span of a view. Without weekends a week is a work week; a month always has seven days.
-}
spanOf : Bool -> Mode -> TimeGrid.Span
spanOf weekends mode =
    case mode of
        DayMode ->
            TimeGrid.day

        WorkWeekMode ->
            TimeGrid.workWeek

        MonthMode ->
            TimeGrid.month Time.Mon

        _ ->
            if weekends then
                TimeGrid.week Time.Mon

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
            Date.addDays (7 * direction) model.focus

        WeekMode ->
            Date.addDays (7 * direction) model.focus

        MonthMode ->
            Date.addMonths direction model.focus

        AgendaMode ->
            Date.addDays (30 * direction) model.focus


mondayOf : Date -> Date
mondayOf date =
    Date.addDays (1 - Date.weekday date) date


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


{-| What is fetched: the six weeks of the month around the period on screen, so
moving a day or a week inside a month asks the server nothing.
-}
fetchRange : Shown a -> ( Date, Date )
fetchRange model =
    let
        ( from, to ) =
            visibleRange model

        monthFirst =
            mondayOf (Date.startOfMonth model.focus)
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
