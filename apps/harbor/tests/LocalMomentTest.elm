module LocalMomentTest exposing (suite)

import Expect
import Klar.Date as Date
import Klar.DateTimePicker as DateTimePicker
import LocalMoment exposing (Reading(..))
import Test exposing (Test, describe, test)
import Time
import Zone


{-| Oslo in 2027 as the session gives it: summer time from 28 March 01:00 UTC to 31 October 01:00 UTC.
-}
oslo : Time.Zone
oslo =
    Zone.toZone { name = "Europe/Oslo", default = 60, eras = [ { start = minute "2027-10-31T01:00:00Z", offset = 60 }, { start = minute "2027-03-28T01:00:00Z", offset = 120 } ] }


minute : String -> Int
minute iso =
    Date.posixFromIso iso |> Maybe.map (\t -> Time.posixToMillis t // 60000) |> Maybe.withDefault 0


read : String -> List String
read iso =
    case DateTimePicker.fromIso iso |> Maybe.map (LocalMoment.read oslo) of
        Just (Once a) ->
            [ short a ]

        Just (Twice a b) ->
            [ short a, short b ]

        Just Never ->
            []

        Nothing ->
            [ "not a time" ]


short : Time.Posix -> String
short =
    Date.posixToIso >> String.left 16


suite : Test
suite =
    describe "A time on the wall clock (H29)"
        [ test "an hour that the spring change skips is no time" <|
            \_ ->
                List.map read [ "2027-03-28T01:59", "2027-03-28T02:00", "2027-03-28T02:59", "2027-03-28T03:00" ]
                    |> Expect.equal [ [ "2027-03-28T00:59" ], [], [], [ "2027-03-28T01:00" ] ]
        , test "the hour that the autumn change repeats is two times" <|
            \_ ->
                List.map read [ "2027-10-31T01:59", "2027-10-31T02:30", "2027-10-31T03:00" ]
                    |> Expect.equal [ [ "2027-10-30T23:59" ], [ "2027-10-31T00:30", "2027-10-31T01:30" ], [ "2027-10-31T02:00" ] ]
        , test "nine o'clock is nine o'clock on both sides of a change" <|
            \_ ->
                List.map read [ "2027-03-26T09:00", "2027-03-29T09:00" ]
                    |> Expect.equal [ [ "2027-03-26T08:00" ], [ "2027-03-29T07:00" ] ]
        ]
