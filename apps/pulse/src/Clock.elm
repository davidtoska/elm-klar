module Clock exposing (offset, shifted, zone)

{-| The server's clock in the browser (plan 5.1). The browser's own clock is never used directly:
`offset` is how far the server is ahead of the browser, and `shifted` gives the server's time
from the browser's.
-}

import Time


{-| Server now minus browser now, in milliseconds.
-}
offset : Time.Posix -> Time.Posix -> Int
offset serverNow browserNow =
    Time.posixToMillis serverNow - Time.posixToMillis browserNow


shifted : Int -> Time.Posix -> Time.Posix
shifted ms browserNow =
    Time.millisToPosix (Time.posixToMillis browserNow + ms)


{-| A zone from the offsets the server lists (the moment each starts, in ms, and the minutes).
Daylight saving changes are inside the list, so no time zone database is needed.
-}
zone : List { at : Int, minutes : Int } -> Time.Zone
zone steps =
    case List.sortBy .at steps of
        [] ->
            Time.utc

        first :: _ ->
            Time.customZone first.minutes
                (List.map (\step -> { start = step.at // 60000, offset = step.minutes }) (List.sortBy (\s -> -s.at) steps))
