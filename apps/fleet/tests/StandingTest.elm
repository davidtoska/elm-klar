module StandingTest exposing (suite)

import Api.Standing as Standing
import Copy.Standing as Words
import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "standing orders"
        [ test "the stored rule reads as a sentence in both languages" <|
            \_ ->
                [ Words.rule Locale.en "2026-12-14" "FREQ=WEEKLY;BYDAY=MO,TH", Words.rule Locale.nb "2026-12-14" "FREQ=WEEKLY;BYDAY=MO,TH" ]
                    |> Expect.equal [ "Weekly on Monday and Thursday", "Ukentlig på mandag og torsdag" ]
        , test "a rule that cannot be read shows as it is stored" <|
            \_ -> Words.rule Locale.en "2026-12-14" "every other day" |> Expect.equal "every other day"
        , test "one parcel and one order are not plural" <|
            \_ ->
                Words.summary Locale.en { window = "08:00 – 12:00", parcels = 1, weight = "12 kg", orders = 1 }
                    |> Expect.equal "08:00 – 12:00 · 1 parcel · 12 kg · 1 order made"
        , test "the answer of a save has the row and the orders it made" <|
            \_ ->
                D.decodeString Standing.answerDecoder
                    """{"made":["NF-100858"],"standing":{"id":7,"customerId":1,"addressId":3,"street":"Testveien 1","city":"Oslo","depotId":1,"rrule":"FREQ=DAILY","startOn":"2026-12-13","windowFromMin":480,"windowToMin":720,"weightG":12000,"volumeL":0,"parcels":1,"cooled":false,"priceMinor":0,"active":true,"version":1,"dates":["2026-12-14"],"orders":1,"due":0}}"""
                    |> Result.map (\a -> ( a.made, a.standing.dates, a.standing.version ))
                    |> Expect.equal (Ok ( [ "NF-100858" ], [ "2026-12-14" ], 1 ))
        ]
