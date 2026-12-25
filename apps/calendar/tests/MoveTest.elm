module MoveTest exposing (suite)

{-| An occurrence that was dragged to another time: drawn there, and found there by the focus.
-}

import Api.Occurrences as Served
import Expect
import Json.Decode as Decode
import Klar.Date as Date exposing (Date)
import Klar.TimeGrid as TimeGrid
import Occurrence exposing (Occurrence)
import Page.Calendar.Draft as Draft
import Test exposing (Test, describe, test)
import Time


item : String -> String -> List Served.Occurrence
item start rest =
    Decode.decodeString Served.decoder
        ("""{"items":[{"calendarId":"c@x","eventId":"series","startMs":""" ++ start ++ ""","endMs":""" ++ start ++ ""","zone":"UTC","role":"owner","invited":false,"response":"","masked":"none","title":"T","location":"","organizer":"","attendeeCount":0,"status":"confirmed","tentative":false,"transparent":false,"eventType":"default","recurring":true,"moved":false,"hasRoom":false,""" ++ rest ++ """}],"truncated":false,"stale":[]}""")
        |> Result.map .items
        |> Result.withDefault []


drawn : Served.Occurrence -> Occurrence
drawn =
    Occurrence.fromServed Time.utc []


date : String -> Date
date iso =
    Date.fromIso iso |> Maybe.withDefault (Date.fromEpochDay 0)


suite : Test
suite =
    describe "a moved occurrence"
        [ test "only the date that was dragged moves, and the grid finds it under the key it is given" <|
            \_ ->
                case item "1000000" "\"allDay\":false" ++ item "9000000" "\"allDay\":false" of
                    [ first, second ] ->
                        let
                            when =
                                TimeGrid.Timed { start = Time.millisToPosix 2000000, end = Time.millisToPosix 3000000 }
                        in
                        Expect.all
                            [ \_ ->
                                Draft.shifted (drawn first) "alone" when [ first, second ]
                                    |> List.map Served.key
                                    |> Expect.equal [ "c@x/alone/2000000", "c@x/series/9000000" ]
                            , \_ -> Draft.landed (drawn first) "alone" when |> Expect.equal "c@x/alone/2000000"
                            ]
                            ()

                    _ ->
                        Expect.fail "the answer does not decode"
        , test "a whole day moves by days" <|
            \_ ->
                case item "1797206400000" "\"allDay\":true,\"from\":\"2026-12-14\",\"to\":\"2026-12-14\"" of
                    [ day ] ->
                        Draft.landed (drawn day) "series" (TimeGrid.AllDay { from = date "2026-12-16", to = date "2026-12-16" })
                            |> Expect.equal "c@x/series/1797379200000"

                    _ ->
                        Expect.fail "the answer does not decode"
        ]
