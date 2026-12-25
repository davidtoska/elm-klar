module Page.Calendar.Gone exposing (nearest)

{-| Where the focus goes when an event is deleted from the calendar: to the event that was nearest to it.
-}

import Klar.Date as Date
import Occurrence exposing (Occurrence)


{-| The occurrence nearest to the one that is gone, among those on screen: one of the same day before one
of another day, and then the one that starts closest to it. The other dates of its series may be gone too.
-}
nearest : Occurrence -> List Occurrence -> Maybe Occurrence
nearest gone occurrences =
    occurrences
        |> List.filter (\o -> o.event.id /= gone.event.id && series o /= gone.event.id && (series gone == "" || o.event.id /= series gone && series o /= series gone))
        |> List.sortBy (\o -> ( abs (Date.diffDays gone.date o.date), abs (o.start - gone.start) ))
        |> List.head


series : Occurrence -> String
series o =
    Maybe.map .seriesId o.served |> Maybe.withDefault ""
