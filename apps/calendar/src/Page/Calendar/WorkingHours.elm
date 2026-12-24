module Page.Calendar.WorkingHours exposing (bounds, shades)

{-| The person's working hours as the grid takes them: shaded stretches, and the hours "Working
hours only" keeps. Before they are known they are 08:00 to 17:00 on weekdays.
-}

import Api.People exposing (Hour)
import Klar.TimeGrid as TimeGrid
import Time


shades : List Hour -> List { days : List Time.Weekday, from : Int, to : Int }
shades hours =
    if List.isEmpty hours then
        [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = 480, to = 1020 } ]

    else
        List.map (\hour -> { days = [ weekday hour.weekday ], from = minute hour.from, to = minute hour.to }) hours


{-| The whole hours from the earliest start to the latest end of the week.
-}
bounds : List Hour -> { from : Int, to : Int }
bounds hours =
    { from = shades hours |> List.map .from |> List.minimum |> Maybe.withDefault 480 |> (\m -> m // 60)
    , to = shades hours |> List.map .to |> List.maximum |> Maybe.withDefault 1020 |> (\m -> (m + 59) // 60)
    }


minute : String -> Int
minute text =
    case String.split ":" text |> List.filterMap String.toInt of
        [ h, m ] ->
            h * 60 + m

        _ ->
            0


weekday : Int -> Time.Weekday
weekday n =
    case n of
        1 ->
            Time.Mon

        2 ->
            Time.Tue

        3 ->
            Time.Wed

        4 ->
            Time.Thu

        5 ->
            Time.Fri

        6 ->
            Time.Sat

        _ ->
            Time.Sun
