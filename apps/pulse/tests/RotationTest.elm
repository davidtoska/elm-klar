module RotationTest exposing (suite)

import Expect
import Klar.Date as Date exposing (Date)
import Klar.Recurrence as Recurrence exposing (Rule)
import Rotation
import Test exposing (Test, describe, test)
import Time


{-| Monday 7 December 2026.
-}
monday : Date
monday =
    Date.fromIso "2026-12-07" |> Maybe.withDefault (Date.fromPosix Time.utc (Time.millisToPosix 0))


withRule : Recurrence.Pattern -> List Recurrence.Option -> (Rule -> Expect.Expectation) -> Expect.Expectation
withRule pattern options check =
    case Recurrence.rule pattern options of
        Ok rule ->
            check rule

        Err _ ->
            Expect.fail "the rule of the test is no rule"


period : String -> Recurrence.Pattern -> List Recurrence.Option -> Result Rotation.Problem Int -> Test
period name pattern options expected =
    test name (\_ -> withRule pattern options (Rotation.periodDays >> Expect.equal expected))


weekly : Recurrence.Pattern
weekly =
    Recurrence.weekly Time.Mon [ Time.Mon ]


layer : Rule -> Rotation.Layer
layer rule =
    { name = "Weekly", startsOn = monday, endsOn = Nothing, rule = rule, members = [ 4, 5, 6 ] }


iso : List Rotation.Handoff -> List ( String, Int )
iso =
    List.map (\h -> ( Date.toIso h.date, h.member ))


suite : Test
suite =
    describe "Rotation"
        [ period "every day is a period of one day" Recurrence.daily [] (Ok 1)
        , period "every third day is three days" Recurrence.daily [ Recurrence.every 3 ] (Ok 3)
        , period "every week on Monday is seven days" weekly [] (Ok 7)
        , period "every second week is fourteen days" weekly [ Recurrence.every 2 ] (Ok 14)
        , period "two weekdays are no rotation" (Recurrence.weekly Time.Mon [ Time.Mon, Time.Thu ]) [] (Err Rotation.SeveralWeekdays)
        , period "a monthly rule is refused" (Recurrence.monthlyOnDay 1) [] (Err Rotation.NotDailyOrWeekly)
        , period "a yearly rule is refused" (Recurrence.yearlyOnDate Time.Dec 24) [] (Err Rotation.NotDailyOrWeekly)
        , period "a rule with an end is refused" weekly [ Recurrence.ends (Recurrence.after 10) ] (Err Rotation.HasEnd)
        , period "every 53rd week is too long" weekly [ Recurrence.every 53 ] (Err Rotation.TooLong)
        , test "the server gets a rule it reads: every second week on Monday" <|
            \_ -> withRule weekly [ Recurrence.every 2 ] (Recurrence.toRRule >> Expect.equal "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO")
        , test "a Monday rule cannot start on a Tuesday" <|
            \_ -> withRule weekly [] (\rule -> ( Rotation.firstDayFits rule monday, Rotation.firstDayFits rule (Date.addDays 1 monday) ) |> Expect.equal ( True, False ))
        , test "the handoffs go around the members in their order, also far from the start" <|
            \_ ->
                withRule weekly
                    []
                    (\rule ->
                        Rotation.handoffs { from = Date.addDays 15 monday, to = Date.addDays 42 monday } (layer rule)
                            |> iso
                            |> Expect.equal [ ( "2026-12-28", 4 ), ( "2027-01-04", 5 ), ( "2027-01-11", 6 ), ( "2027-01-18", 4 ) ]
                    )
        , test "a layer has no handoff after its last day" <|
            \_ ->
                withRule weekly
                    []
                    (\rule ->
                        let
                            base =
                                layer rule
                        in
                        Rotation.handoffs { from = monday, to = Date.addDays 30 monday } { base | endsOn = Just (Date.addDays 7 monday) }
                            |> iso
                            |> Expect.equal [ ( "2026-12-07", 4 ), ( "2026-12-14", 5 ) ]
                    )
        ]
