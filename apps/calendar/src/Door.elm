module Door exposing (State(..), arriving, coming, mayBook, state)

{-| What the display at a door says at a moment (E3): is the room free or busy and until when, which
booking may be checked in to, and what comes next. The moment is milliseconds by the server's clock.
-}

import Api.Door exposing (Booking)


{-| Free until the next booking today, if there is one, or busy with one.
-}
type State
    = Free (Maybe Booking)
    | Busy Booking


state : Int -> List Booking -> State
state now bookings =
    case List.filter (\booking -> booking.startMs <= now && now < booking.endMs) bookings of
        booking :: _ ->
            Busy booking

        [] ->
            Free (List.head (coming now bookings))


{-| The bookings that have not begun.
-}
coming : Int -> List Booking -> List Booking
coming now =
    List.filter (\booking -> booking.startMs > now)


{-| The booking whose people may say that they came: from five minutes before it to ten minutes after.
-}
arriving : Int -> List Booking -> Maybe Booking
arriving now =
    List.filter (\booking -> not booking.checkedIn && booking.startMs - minutes 5 <= now && now <= booking.startMs + minutes 10)
        >> List.head


{-| Whether the room is free for the next half hour.
-}
mayBook : Int -> List Booking -> Bool
mayBook now =
    List.all (\booking -> booking.endMs <= now || booking.startMs >= now + minutes 30)


minutes : Int -> Int
minutes n =
    n * 60000
