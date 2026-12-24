module SlotTest exposing (suite)

{-| The free times of a booking page on the visitor's own calendar (E2), and the address made of a
title (E1).
-}

import Expect
import Klar.Date as Date exposing (Date)
import Slots
import Test exposing (Test, describe, test)
import Time


date : String -> Date
date iso =
    Date.fromIso iso |> Maybe.withDefault (Date.fromEpochDay 0)


ms : String -> Int
ms iso =
    Date.posixFromIso iso |> Maybe.map Time.posixToMillis |> Maybe.withDefault 0


west : Time.Zone
west =
    Time.customZone (-5 * 60) []


suite : Test
suite =
    describe "Slots"
        [ test "a time late in the evening in Europe is the same day further west, and the day before after midnight" <|
            \_ ->
                Slots.byDay west (List.map ms [ "2027-03-11T09:00:00Z", "2027-03-11T02:00:00Z", "2027-03-10T14:00:00Z" ])
                    |> Expect.equal
                        [ ( date "2027-03-10", List.map ms [ "2027-03-10T14:00:00Z", "2027-03-11T02:00:00Z" ] )
                        , ( date "2027-03-11", [ ms "2027-03-11T09:00:00Z" ] )
                        ]
        , test "the times of one day" <|
            \_ ->
                Slots.byDay Time.utc [ ms "2027-03-10T14:00:00Z", ms "2027-03-11T09:00:00Z" ]
                    |> Slots.on (date "2027-03-11")
                    |> Expect.equal [ ms "2027-03-11T09:00:00Z" ]
        , test "no more days are asked about than the page is open for, and one at either end" <|
            \_ ->
                Slots.window { first = date "2027-03-08", last = date "2027-03-22" } { from = date "2027-03-01", to = date "2027-04-11" }
                    |> Expect.equal (Just { from = date "2027-03-07", to = date "2027-03-23" })
        , test "a month beyond them is not asked about" <|
            \_ ->
                Slots.window { first = date "2027-03-08", last = date "2027-03-22" } { from = date "2027-04-26", to = date "2027-06-06" }
                    |> Expect.equal Nothing
        , test "a browser that only knows its offset gets the first zone that has it" <|
            \_ ->
                Slots.zoneFor -300 [ { name = "Europe/Oslo", offset = 60 }, { name = "America/New_York", offset = -300 }, { name = "America/Lima", offset = -300 } ]
                    |> Expect.equal (Just "America/New_York")
        , test "an address of a title" <|
            \_ ->
                List.map Slots.slugOf [ "30 min intro!", "  Møte på Ås  ", "???", String.repeat 13 "ab " ++ "c" ]
                    |> Expect.equal [ "30-min-intro", "mote-pa-as", "", "ab-ab-ab-ab-ab-ab-ab-ab-ab-ab-ab-ab-ab-c" ]
        ]
