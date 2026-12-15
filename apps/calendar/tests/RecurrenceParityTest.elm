module RecurrenceParityTest exposing (suite)

{-| The 24 parity cases of the plan (section 9). `Klar.Recurrence` is the
authority; `server/rrule_test.go` (`TestRRuleParityCases`) holds the same table
with the same expected values. A case is a rule, a start, a range, the skipped
dates, and a fingerprint of the dates `Recurrence.between` gives: how many, the
sum of their epoch day numbers, the first three and the last three (the last
three are empty for a result of three or fewer).

Change a value here only together with the Go table.

-}

import Expect
import Klar.Date as Date exposing (Date)
import Klar.Locale as Locale
import Klar.Recurrence as Recurrence
import Test exposing (Test, describe, test)


type alias Case =
    { name : String
    , rrule : String
    , start : String
    , from : String
    , to : String
    , exdates : List String
    }


type alias Fingerprint =
    { count : Int
    , sum : Int
    , head : List String
    , tail : List String
    }


date : String -> Date
date text =
    Date.fromIso text |> Maybe.withDefault (Date.fromEpochDay 0)


fingerprint : Case -> Result String Fingerprint
fingerprint c =
    Recurrence.fromRRule { start = date c.start } c.rrule
        |> Result.mapError (Recurrence.problemText Locale.en)
        |> Result.map
            (\rule ->
                let
                    dates =
                        Recurrence.withExceptions (List.map date c.exdates) rule
                            |> Recurrence.between { start = date c.start, from = date c.from, to = date c.to }
                            |> .dates

                    n =
                        List.length dates
                in
                { count = n
                , sum = List.sum (List.map Date.toEpochDay dates)
                , head = List.map Date.toIso (List.take 3 dates)
                , tail =
                    if n > 3 then
                        List.map Date.toIso (List.drop (n - 3) dates)

                    else
                        []
                }
            )


check : ( Case, Fingerprint ) -> Test
check ( c, expected ) =
    test c.name <|
        \_ ->
            fingerprint c
                |> Expect.equal (Ok expected)


suite : Test
suite =
    describe "RecurrenceParity" (List.map check cases)


case_ : String -> String -> String -> String -> String -> List String -> Case
case_ name rrule start from to exdates =
    { name = name, rrule = rrule, start = start, from = from, to = to, exdates = exdates }


fp : Int -> Int -> List String -> List String -> Fingerprint
fp count sum head tail =
    { count = count, sum = sum, head = head, tail = tail }


cases : List ( Case, Fingerprint )
cases =
    [ ( case_ "1 daily" "FREQ=DAILY" "2027-01-01" "2027-01-01" "2027-12-31" []
      , fp 365 7665365 [ "2027-01-01", "2027-01-02", "2027-01-03" ] [ "2027-12-29", "2027-12-30", "2027-12-31" ]
      )
    , ( case_ "2 every third day" "FREQ=DAILY;INTERVAL=3" "2027-01-01" "2027-01-01" "2027-12-31" []
      , fp 122 2562061 [ "2027-01-01", "2027-01-04", "2027-01-07" ] [ "2027-12-24", "2027-12-27", "2027-12-30" ]
      )
    , ( case_ "3 weekly Wednesday" "FREQ=WEEKLY;BYDAY=WE" "2027-01-06" "2027-01-06" "2028-01-05" []
      , fp 53 1113318 [ "2027-01-06", "2027-01-13", "2027-01-20" ] [ "2027-12-22", "2027-12-29", "2028-01-05" ]
      )
    , ( case_ "4 weekdays" "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR" "2027-01-04" "2027-01-04" "2028-01-03" []
      , fp 261 5481836 [ "2027-01-04", "2027-01-05", "2027-01-06" ] [ "2027-12-30", "2027-12-31", "2028-01-03" ]
      )
    , ( case_ "5 every second Monday across the year end" "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO" "2026-12-07" "2026-12-07" "2027-12-06" []
      , fp 27 566352 [ "2026-12-07", "2026-12-21", "2027-01-04" ] [ "2027-11-08", "2027-11-22", "2027-12-06" ]
      )
    , ( case_ "6 Monday rule started on a Tuesday" "FREQ=WEEKLY;BYDAY=MO" "2027-01-05" "2027-01-05" "2028-01-04" []
      , fp 52 1092390 [ "2027-01-11", "2027-01-18", "2027-01-25" ] [ "2027-12-20", "2027-12-27", "2028-01-03" ]
      )
    , ( case_ "7 monthly on the 15th" "FREQ=MONTHLY;BYMONTHDAY=15" "2027-01-15" "2027-01-15" "2028-01-14" []
      , fp 12 251994 [ "2027-01-15", "2027-02-15", "2027-03-15" ] [ "2027-10-15", "2027-11-15", "2027-12-15" ]
      )
    , ( case_ "8 monthly on the last day" "FREQ=MONTHLY;BYMONTHDAY=-1" "2027-01-31" "2027-01-31" "2028-01-30" []
      , fp 12 252179 [ "2027-01-31", "2027-02-28", "2027-03-31" ] [ "2027-10-31", "2027-11-30", "2027-12-31" ]
      )
    , ( case_ "9 monthly on the 30th or the last day" "FREQ=MONTHLY;BYMONTHDAY=28,29,30;BYSETPOS=-1" "2027-01-30" "2027-01-30" "2028-01-29" []
      , fp 12 252172 [ "2027-01-30", "2027-02-28", "2027-03-30" ] [ "2027-10-30", "2027-11-30", "2027-12-30" ]
      )
    , ( case_ "10 monthly on the 31st skips short months" "FREQ=MONTHLY;BYMONTHDAY=31" "2027-01-31" "2027-01-31" "2028-01-30" []
      , fp 7 147122 [ "2027-01-31", "2027-03-31", "2027-05-31" ] [ "2027-08-31", "2027-10-31", "2027-12-31" ]
      )
    , ( case_ "11 first Monday of the month" "FREQ=MONTHLY;BYDAY=1MO" "2027-01-04" "2027-01-04" "2028-01-03" []
      , fp 13 273045 [ "2027-01-04", "2027-02-01", "2027-03-01" ] [ "2027-11-01", "2027-12-06", "2028-01-03" ]
      )
    , ( case_ "12 last Friday of the month" "FREQ=MONTHLY;BYDAY=-1FR" "2027-01-29" "2027-01-29" "2028-01-28" []
      , fp 13 273356 [ "2027-01-29", "2027-02-26", "2027-03-26" ] [ "2027-11-26", "2027-12-31", "2028-01-28" ]
      )
    , ( case_ "13 every third month on the 10th" "FREQ=MONTHLY;INTERVAL=3;BYMONTHDAY=10" "2027-01-10" "2027-01-10" "2028-01-09" []
      , fp 4 83856 [ "2027-01-10", "2027-04-10", "2027-07-10" ] [ "2027-04-10", "2027-07-10", "2027-10-10" ]
      )
    , ( case_ "14 yearly on 20 October" "FREQ=YEARLY" "2026-10-20" "2026-10-20" "2030-10-20" []
      , fp 5 107383 [ "2026-10-20", "2027-10-20", "2028-10-20" ] [ "2028-10-20", "2029-10-20", "2030-10-20" ]
      )
    , ( case_ "15 yearly on 29 February, 28 February otherwise" "FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=28,29;BYSETPOS=-1" "2028-02-29" "2028-02-29" "2036-02-29" []
      , fp 9 204333 [ "2028-02-29", "2029-02-28", "2030-02-28" ] [ "2034-02-28", "2035-02-28", "2036-02-29" ]
      )
    , ( case_ "16 yearly on 29 February, skipping" "FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=29" "2028-02-29" "2028-02-29" "2036-02-29" []
      , fp 3 68112 [ "2028-02-29", "2032-02-29", "2036-02-29" ] []
      )
    , ( case_ "17 last Sunday of October" "FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU" "2026-10-25" "2026-10-25" "2030-10-25" []
      , fp 4 85209 [ "2026-10-25", "2027-10-31", "2028-10-29" ] [ "2027-10-31", "2028-10-29", "2029-10-28" ]
      )
    , ( case_ "18 ten days" "FREQ=DAILY;COUNT=10" "2027-03-01" "2027-03-01" "2028-02-29" []
      , fp 10 208825 [ "2027-03-01", "2027-03-02", "2027-03-03" ] [ "2027-03-08", "2027-03-09", "2027-03-10" ]
      )
    , ( case_ "19 ten days with two skipped" "FREQ=DAILY;COUNT=10" "2027-03-01" "2027-03-01" "2028-02-29" [ "2027-03-03", "2027-03-07" ]
      , fp 8 167061 [ "2027-03-01", "2027-03-02", "2027-03-04" ] [ "2027-03-08", "2027-03-09", "2027-03-10" ]
      )
    , ( case_ "20 Thursdays until a Thursday" "FREQ=WEEKLY;BYDAY=TH;UNTIL=20270128" "2027-01-07" "2027-01-07" "2028-01-06" []
      , fp 4 83342 [ "2027-01-07", "2027-01-14", "2027-01-21" ] [ "2027-01-14", "2027-01-21", "2027-01-28" ]
      )
    , ( case_ "21 until before the start" "FREQ=DAILY;UNTIL=20261231" "2027-01-01" "2027-01-01" "2027-12-31" []
      , fp 0 0 [] []
      )
    , ( case_ "22 daily on Monday and Tuesday" "FREQ=DAILY;BYDAY=MO,TU" "2027-01-04" "2027-01-04" "2028-01-03" []
      , fp 105 2205290 [ "2027-01-04", "2027-01-05", "2027-01-11" ] [ "2027-12-27", "2027-12-28", "2028-01-03" ]
      )
    , ( case_ "23 last day of March" "FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=-1" "2027-03-31" "2027-03-31" "2031-03-31" []
      , fp 5 108194 [ "2027-03-31", "2028-03-31", "2029-03-31" ] [ "2029-03-31", "2030-03-31", "2031-03-31" ]
      )
    , ( case_ "24 62 days from the middle of the series" "FREQ=DAILY" "2027-01-01" "2027-03-15" "2027-05-15" []
      , fp 62 1297195 [ "2027-03-15", "2027-03-16", "2027-03-17" ] [ "2027-05-13", "2027-05-14", "2027-05-15" ]
      )
    ]
