module DoorTest exposing (suite)

import Api.Door exposing (Booking)
import Door exposing (State(..))
import Expect
import Test exposing (Test, describe, test)


at : Int -> Int
at minute =
    minute * 60000


booking : Int -> Int -> Booking
booking from to =
    { startMs = at from, endMs = at to, from = String.fromInt from, to = String.fromInt to, title = "", checkedIn = False }


ten : Booking
ten =
    booking 600 660


noon : Booking
noon =
    booking 720 780


suite : Test
suite =
    describe "Door"
        [ test "free until the next booking, busy from its start, free from its end" <|
            \_ ->
                List.map (\minute -> Door.state (at minute) [ ten, noon ]) [ 599, 600, 659, 660, 780 ]
                    |> Expect.equal [ Free (Just ten), Busy ten, Busy ten, Free (Just noon), Free Nothing ]
        , test "check-in is open from five minutes before to ten after, once" <|
            \_ ->
                ( List.map (\minute -> Door.arriving (at minute) [ ten, noon ] /= Nothing) [ 594, 595, 610, 611 ]
                , Door.arriving (at 600) [ { ten | checkedIn = True } ]
                )
                    |> Expect.equal ( [ False, True, True, False ], Nothing )
        , test "the room is booked at the door when the next half hour is free" <|
            \_ ->
                List.map (\minute -> Door.mayBook (at minute) [ ten, noon ]) [ 570, 571, 630, 660, 690, 691, 780 ]
                    |> Expect.equal [ True, False, False, True, True, False, True ]
        ]
