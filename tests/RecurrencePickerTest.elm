module RecurrencePickerTest exposing (suite)

{-| Klar.RecurrencePicker: the value it builds from what the user does (driven
through the rendered form, with real events), the problems of an incomplete
form, the weekday that cannot be turned off, `setValue` as the inverse of `value`,
and the accessibility of the markup.
-}

import Expect
import Fuzz
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar
import Klar.Date as Date exposing (Date)
import Klar.Locale as Locale
import Klar.Recurrence as Recurrence exposing (Rule)
import Klar.RecurrencePicker as RecurrencePicker exposing (Msg, State)
import Klar.Settings as Settings
import Support.Css as Css
import Support.RecurrenceFuzz exposing (paramsFuzzer, startFuzzer)
import Support.RecurrenceReference as Reference exposing (date)
import Test exposing (Test, describe, fuzz2, fuzz3, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)
import Time exposing (Month(..), Weekday(..))


suite : Test
suite =
    describe "Klar.RecurrencePicker"
        [ startTests
        , frequencyTests
        , weekdayTests
        , monthlyTests
        , missingDayTests
        , endTests
        , problemTests
        , setRuleTests
        , textTests
        , markupTests
        , loadedRuleTests
        , choiceTests
        , endBeforeStartTests
        , skippedTests
        , wordsTests
        , previewTests
        , fixTests
        ]



-- DRIVING THE FORM


id : String
id =
    "repeat"


type alias Attributes =
    List (RecurrencePicker.Attribute Msg)


viewOf : Attributes -> State -> Html Msg
viewOf attributes state =
    RecurrencePicker.view identity attributes state


query : Attributes -> State -> Query.Single Msg
query attributes state =
    Query.fromHtml (viewOf attributes state)


{-| Sends an event to the one element that matches, and runs the message it
makes through `update`.
-}
send : List Selector -> ( String, Encode.Value ) -> State -> Result String State
send find event state =
    query [] state
        |> Query.find find
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (RecurrencePicker.update msg state))


changed : ( String, Encode.Value )
changed =
    Event.custom "change" (Encode.object [])


{-| A choice of a radio group or a segmented control. The DOM value of a radio
button is its position (the values of the options are the picker's own), so the
choices of each group are listed in the order they are shown.
-}
radio : List String -> String -> String -> State -> Result String State
radio order group choice =
    let
        position =
            List.indexedMap Tuple.pair order
                |> List.filter (\( _, key ) -> key == choice)
                |> List.head
                |> Maybe.map Tuple.first
                |> Maybe.withDefault -1
    in
    send
        [ Selector.tag "input"
        , Selector.attribute (Attr.name group)
        , Selector.attribute (Attr.value (String.fromInt position))
        ]
        changed


frequency : String -> State -> Result String State
frequency =
    radio [ "once", "daily", "weekly", "monthly", "yearly" ] id


ends : String -> State -> Result String State
ends =
    radio [ "never", "after", "on" ] (id ++ "-end")


{-| A choice of the day, for a start that offers the day, the n-th weekday and
the last weekday.
-}
by : String -> State -> Result String State
by =
    byAmong [ "day", "nth", "last" ]


{-| A choice of the day among the choices the start offers, in the order they
are shown: the day, the n-th weekday, then the last weekday and the last day of
the month when the start gives them.
-}
byAmong : List String -> String -> State -> Result String State
byAmong order =
    radio order (id ++ "-by")


{-| The choice of the day at a place, counted from 0.
-}
byAt : Int -> State -> Result String State
byAt position =
    send
        [ Selector.tag "input"
        , Selector.attribute (Attr.name (id ++ "-by"))
        , Selector.attribute (Attr.value (String.fromInt position))
        ]
        changed


missing : String -> State -> Result String State
missing =
    radio [ "last", "skip" ] (id ++ "-missing")


typeInto : String -> String -> State -> Result String State
typeInto inputId text =
    send [ Selector.id inputId ] (Event.input text)


tick : Int -> Bool -> State -> Result String State
tick weekday on =
    send [ Selector.id (weekdayId weekday) ] (Event.check on)


{-| The checkbox of a weekday: the first one carries the id of the group, the
others the id with their position.
-}
weekdayId : Int -> String
weekdayId weekday =
    if weekday == 1 then
        id ++ "-weekdays"

    else
        id ++ "-weekdays-" ++ String.fromInt (weekday - 1)


run : List (State -> Result String State) -> State -> Result String State
run steps state =
    List.foldl (\step result -> Result.andThen step result) (Ok state) steps


fresh : State
fresh =
    RecurrencePicker.init id (date 2026 10 20)


from : Int -> Int -> Int -> State
from year month day =
    RecurrencePicker.init id (date year month day)


{-| The rule the form holds after the steps, or why they failed.
-}
valueAfter : State -> List (State -> Result String State) -> Result String (Maybe Rule)
valueAfter state steps =
    run steps state |> Result.map RecurrencePicker.value


built : Recurrence.Pattern -> List Recurrence.Option -> Result String (Maybe Rule)
built pattern options =
    Recurrence.rule pattern options
        |> Result.map Just
        |> Result.mapError (Recurrence.problemText Locale.en)


problemAfter : State -> List (State -> Result String State) -> Result String (Maybe String)
problemAfter state steps =
    run steps state
        |> Result.map (RecurrencePicker.problem >> Maybe.map (RecurrencePicker.problemText Locale.en))



-- START


startTests : Test
startTests =
    describe "a new field"
        [ test "does not repeat and has no problem" <|
            \_ ->
                Expect.equal ( Nothing, Nothing ) ( RecurrencePicker.value fresh, RecurrencePicker.problem fresh )
        , test "remembers its start date" <|
            \_ ->
                Expect.equal (date 2026 10 20) (RecurrencePicker.start fresh)
        , test "setStart moves the start date" <|
            \_ ->
                Expect.equal (date 2027 1 5) (RecurrencePicker.start (RecurrencePicker.setStart (date 2027 1 5) fresh))
        , test "the weekday that is ticked first follows the start date" <|
            \_ ->
                Expect.equal (built (Recurrence.weekly Fri []) [])
                    (valueAfter (RecurrencePicker.setStart (date 2026 10 23) fresh) [ frequency "weekly" ])
        , test "a weekday the user chose stays when the start moves" <|
            \_ ->
                Expect.equal (built (Recurrence.weekly Tue [ Wed ]) [])
                    (run [ frequency "weekly", tick 3 True ] fresh
                        |> Result.map (RecurrencePicker.setStart (date 2026 10 23))
                        |> Result.map RecurrencePicker.value
                    )
        ]



-- FREQUENCY


frequencyTests : Test
frequencyTests =
    describe "the frequency and the interval"
        [ test "does not repeat" <|
            \_ ->
                Expect.equal (Ok Nothing) (valueAfter fresh [ frequency "daily", frequency "once" ])
        , test "daily" <|
            \_ ->
                Expect.equal (built Recurrence.daily []) (valueAfter fresh [ frequency "daily" ])
        , test "weekly on the weekday of the start" <|
            \_ ->
                Expect.equal (built (Recurrence.weekly Tue []) []) (valueAfter fresh [ frequency "weekly" ])
        , test "monthly on the day of the start" <|
            \_ ->
                Expect.equal (built (Recurrence.monthlyOnDay 20) []) (valueAfter fresh [ frequency "monthly" ])
        , test "yearly on the date of the start" <|
            \_ ->
                Expect.equal (built (Recurrence.yearlyOnDate Oct 20) []) (valueAfter fresh [ frequency "yearly" ])
        , test "every third week" <|
            \_ ->
                Expect.equal (built (Recurrence.weekly Tue []) [ Recurrence.every 3 ])
                    (valueAfter fresh [ frequency "weekly", typeInto (id ++ "-interval") "3" ])
        , test "a choice with the keyboard does not lose what was typed in the interval" <|
            \_ ->
                Expect.equal (built Recurrence.daily [ Recurrence.every 5 ])
                    (valueAfter fresh [ frequency "weekly", typeInto (id ++ "-interval") "5", frequency "daily" ])
        ]



-- WEEKDAYS


{-| Presses the weekdays one after another on the view as it is now: every message is
made before the first of them is handled.
-}
togetherFromOneView : List ( Int, Bool ) -> State -> Result String State
togetherFromOneView days state =
    days
        |> List.map
            (\( weekday, on ) ->
                query [] state
                    |> Query.find [ Selector.id (weekdayId weekday) ]
                    |> Event.simulate (Event.check on)
                    |> Event.toResult
            )
        |> List.foldl
            (\msg result -> Result.map2 (\m s -> Tuple.first (RecurrencePicker.update m s)) msg result)
            (Ok state)


weekdayTests : Test
weekdayTests =
    let
        refusal state =
            query [] state
                |> Query.find [ Selector.id (id ++ "-note") ]
                |> Query.has [ Selector.text "Tuesday cannot be turned off: at least one weekday has to be selected." ]
    in
    describe "the weekdays"
        [ test "more weekdays can be ticked" <|
            \_ ->
                Expect.equal (built (Recurrence.weekly Tue [ Thu, Sat ]) [])
                    (valueAfter fresh [ frequency "weekly", tick 4 True, tick 6 True ])
        , test "a weekday can be turned off while another is on" <|
            \_ ->
                Expect.equal (built (Recurrence.weekly Thu []) [])
                    (valueAfter fresh [ frequency "weekly", tick 4 True, tick 2 False ])
        , test "two weekdays pressed before the field has redrawn both count" <|
            \_ ->
                Expect.equal (built (Recurrence.weekly Mon [ Tue, Thu ]) [])
                    (valueAfter fresh [ frequency "weekly", togetherFromOneView [ ( 1, True ), ( 4, True ) ] ])
        , test "the same weekday pressed twice before a redraw is as it was" <|
            \_ ->
                Expect.equal (built (Recurrence.weekly Tue []) [])
                    (valueAfter fresh [ frequency "weekly", togetherFromOneView [ ( 4, True ), ( 4, False ) ] ])
        , test "a weekday pressed twice before a redraw takes no other weekday with it" <|
            \_ ->
                Expect.equal (built (Recurrence.weekly Mon [ Tue ]) [])
                    (valueAfter fresh [ frequency "weekly", togetherFromOneView [ ( 1, True ), ( 4, True ), ( 4, False ) ] ])
        , test "two weekdays turned off before a redraw never leave none: the last one stays, with the reason" <|
            \_ ->
                case run [ frequency "weekly", tick 4 True, togetherFromOneView [ ( 2, False ), ( 4, False ) ] ] fresh of
                    Ok state ->
                        Expect.all
                            [ \s -> Expect.equal (built (Recurrence.weekly Thu []) []) (Ok (RecurrencePicker.value s))
                            , \s ->
                                query [] s
                                    |> Query.find [ Selector.id (id ++ "-note") ]
                                    |> Query.has [ Selector.text "Thursday cannot be turned off" ]
                            ]
                            state

                    Err message ->
                        Expect.fail message
        , test "the last weekday cannot be turned off" <|
            \_ ->
                Expect.equal (built (Recurrence.weekly Tue []) [])
                    (valueAfter fresh [ frequency "weekly", tick 2 False ])
        , test "and the field says why, in a status message" <|
            \_ ->
                case run [ frequency "weekly", tick 2 False ] fresh of
                    Ok state ->
                        refusal state

                    Err message ->
                        Expect.fail message
        , test "the message is in Norwegian when the field is" <|
            \_ ->
                case run [ frequency "weekly", tick 2 False ] fresh of
                    Ok state ->
                        query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] state
                            |> Query.find [ Selector.id (id ++ "-note") ]
                            |> Query.has [ Selector.text "Tirsdag kan ikke slås av: minst én ukedag må være valgt." ]

                    Err message ->
                        Expect.fail message
        , test "before any refusal the status element is there and empty" <|
            \_ ->
                case run [ frequency "weekly" ] fresh of
                    Ok state ->
                        Expect.all
                            [ Query.has [ Selector.attribute (Attr.attribute "role" "status") ]
                            , Query.hasNot [ Selector.containing [ Selector.text "cannot be turned off" ] ]
                            ]
                            (query [] state |> Query.find [ Selector.id (id ++ "-note") ])

                    Err message ->
                        Expect.fail message
        , test "the message goes away when a weekday is ticked" <|
            \_ ->
                case run [ frequency "weekly", tick 2 False, tick 3 True ] fresh of
                    Ok state ->
                        query [] state
                            |> Query.hasNot [ Selector.text "cannot be turned off" ]

                    Err message ->
                        Expect.fail message
        ]



-- MONTHLY AND YEARLY


monthlyTests : Test
monthlyTests =
    describe "the day of a monthly and a yearly rule"
        [ test "the choices follow the start: the day and the n-th weekday" <|
            \_ ->
                query [] (runOrFresh [ frequency "monthly" ] fresh)
                    |> Query.find [ Selector.id (id ++ "-by-group") ]
                    |> Expect.all
                        [ Query.has [ Selector.text "On day 20 of the month", Selector.text "On the third Tuesday of the month" ]
                        , Query.hasNot [ Selector.text "last" ]
                        ]
        , test "the n-th weekday" <|
            \_ ->
                Expect.equal (built (Recurrence.monthlyOnWeekday Recurrence.third Tue) [])
                    (valueAfter fresh [ frequency "monthly", by "nth" ])
        , test "the last weekday is offered when the start is the last, and so is the fourth" <|
            \_ ->
                let
                    start =
                        from 2026 10 27
                in
                Expect.equal
                    [ built (Recurrence.monthlyOnWeekday Recurrence.fourth Tue) []
                    , built (Recurrence.monthlyOnWeekday Recurrence.last Tue) []
                    ]
                    [ valueAfter start [ frequency "monthly", by "nth" ]
                    , valueAfter start [ frequency "monthly", by "last" ]
                    ]
        , test "a fifth weekday is the last, and there is no separate choice for it" <|
            \_ ->
                let
                    start =
                        from 2026 10 29
                in
                Expect.all
                    [ \_ -> Expect.equal (built (Recurrence.monthlyOnWeekday Recurrence.last Thu) []) (valueAfter start [ frequency "monthly", by "nth" ])
                    , \_ ->
                        query [] (runOrFresh [ frequency "monthly" ] start)
                            |> Query.find [ Selector.id (id ++ "-by-group") ]
                            |> Expect.all
                                [ Query.has [ Selector.text "On the last Thursday of the month" ]
                                , Query.findAll [ Selector.tag "input", Selector.attribute (Attr.type_ "radio") ] >> Query.count (Expect.equal 2)
                                ]
                    ]
                    ()
        , test "yearly: the date and the n-th weekday of the month" <|
            \_ ->
                Expect.equal
                    [ built (Recurrence.yearlyOnDate Oct 20) []
                    , built (Recurrence.yearlyOnWeekday Recurrence.third Tue Oct) []
                    ]
                    [ valueAfter fresh [ frequency "yearly" ]
                    , valueAfter fresh [ frequency "yearly", by "nth" ]
                    ]
        , test "the choices of a yearly rule say the month" <|
            \_ ->
                query [] (runOrFresh [ frequency "yearly" ] fresh)
                    |> Query.find [ Selector.id (id ++ "-by-group") ]
                    |> Query.has [ Selector.text "On 20 October", Selector.text "On the third Tuesday of October" ]
        , test "the choice follows the start date when it moves" <|
            \_ ->
                Expect.equal (built (Recurrence.monthlyOnWeekday Recurrence.second Wed) [])
                    (run [ frequency "monthly", by "nth" ] fresh
                        |> Result.map (RecurrencePicker.setStart (date 2026 11 11))
                        |> Result.map RecurrencePicker.value
                    )
        , test "a last-weekday choice becomes the n-th when the start is not the last any more" <|
            \_ ->
                Expect.equal (built (Recurrence.monthlyOnWeekday Recurrence.second Wed) [])
                    (run [ frequency "monthly", by "last" ] (from 2026 10 28)
                        |> Result.map (RecurrencePicker.setStart (date 2026 11 11))
                        |> Result.map RecurrencePicker.value
                    )
        ]


runOrFresh : List (State -> Result String State) -> State -> State
runOrFresh steps state =
    run steps state |> Result.withDefault state



-- DAYS THAT SOME MONTHS DO NOT HAVE


missingDayTests : Test
missingDayTests =
    describe "months without the day"
        [ test "the 31st asks what to do, and uses the last day by default" <|
            \_ ->
                Expect.equal (built (Recurrence.monthlyOnDay 31) [])
                    (valueAfter (from 2026 1 31) [ frequency "monthly" ])
        , test "the question is there for the 31st" <|
            \_ ->
                query [] (runOrFresh [ frequency "monthly" ] (from 2026 1 31))
                    |> Query.find [ Selector.id (id ++ "-missing-group") ]
                    |> Query.has [ Selector.text "In months without day 31", Selector.text "Use the last day of the month", Selector.text "Skip the month" ]
        , test "skipping the month" <|
            \_ ->
                Expect.equal (built (Recurrence.monthlyOnDay 31 |> Recurrence.skippingMissingDays) [])
                    (valueAfter (from 2026 1 31) [ frequency "monthly", missing "skip" ])
        , test "there is no question for a day every month has" <|
            \_ ->
                query [] (runOrFresh [ frequency "monthly" ] fresh)
                    |> Query.findAll [ Selector.id (id ++ "-missing-group") ]
                    |> Query.count (Expect.equal 0)
        , test "there is no question for the n-th weekday" <|
            \_ ->
                query [] (runOrFresh [ frequency "monthly", by "nth" ] (from 2026 1 31))
                    |> Query.findAll [ Selector.id (id ++ "-missing-group") ]
                    |> Query.count (Expect.equal 0)
        , test "29 February asks about the years without it" <|
            \_ ->
                Expect.equal
                    [ built (Recurrence.yearlyOnDate Feb 29) []
                    , built (Recurrence.yearlyOnDate Feb 29 |> Recurrence.skippingMissingDays) []
                    ]
                    [ valueAfter (from 2028 2 29) [ frequency "yearly" ]
                    , valueAfter (from 2028 2 29) [ frequency "yearly", missing "skip" ]
                    ]
        , test "and says so" <|
            \_ ->
                query [] (runOrFresh [ frequency "yearly" ] (from 2028 2 29))
                    |> Query.find [ Selector.id (id ++ "-missing-group") ]
                    |> Query.has [ Selector.text "In years without 29 February", Selector.text "Use 28 February" ]
        ]



-- THE END


endTests : Test
endTests =
    describe "how the rule ends"
        [ test "never, by default" <|
            \_ ->
                Expect.equal (built Recurrence.daily []) (valueAfter fresh [ frequency "daily", ends "never" ])
        , test "after a number of times" <|
            \_ ->
                Expect.equal (built Recurrence.daily [ Recurrence.ends (Recurrence.after 10) ])
                    (valueAfter fresh [ frequency "daily", ends "after" ])
        , test "after the number that was typed" <|
            \_ ->
                Expect.equal (built Recurrence.daily [ Recurrence.ends (Recurrence.after 4) ])
                    (valueAfter fresh [ frequency "daily", ends "after", typeInto (id ++ "-count") "4" ])
        , test "on a date" <|
            \_ ->
                Expect.equal (built (Recurrence.weekly Tue []) [ Recurrence.ends (Recurrence.until (date 2027 12 31)) ])
                    (valueAfter fresh [ frequency "weekly", ends "on", typeInto (id ++ "-until") "2027-12-31" ])
        , test "going back to never forgets nothing but ends the rule" <|
            \_ ->
                Expect.equal (built Recurrence.daily [])
                    (valueAfter fresh [ frequency "daily", ends "after", typeInto (id ++ "-count") "4", ends "never" ])
        , test "the number field and the date field are only there for their choice" <|
            \_ ->
                let
                    present theId steps check =
                        query [] (runOrFresh steps fresh)
                            |> Query.findAll [ Selector.id theId ]
                            |> Query.count check
                in
                Expect.all
                    [ \_ -> present (id ++ "-count") [ frequency "daily" ] (Expect.equal 0)
                    , \_ -> present (id ++ "-count") [ frequency "daily", ends "after" ] (Expect.equal 1)
                    , \_ -> present (id ++ "-until") [ frequency "daily", ends "after" ] (Expect.equal 0)
                    , \_ -> present (id ++ "-until") [ frequency "daily", ends "on" ] (Expect.equal 1)
                    ]
                    ()
        ]



-- PROBLEMS


problemTests : Test
problemTests =
    describe "an incomplete form"
        [ test "an empty interval has no value and a problem" <|
            \_ ->
                Expect.equal ( Ok Nothing, Ok (Just "Enter how often it repeats: a whole number, 1 or more.") )
                    ( valueAfter fresh [ frequency "weekly", typeInto (id ++ "-interval") "" ]
                    , problemAfter fresh [ frequency "weekly", typeInto (id ++ "-interval") "" ]
                    )
        , test "0, a fraction and a number above the largest are not an interval" <|
            \_ ->
                Expect.equal
                    (Ok [ True, True, True ])
                    (Result.map (List.map (\value -> value == Nothing))
                        (List.foldr (Result.map2 (::))
                            (Ok [])
                            [ valueAfter fresh [ frequency "daily", typeInto (id ++ "-interval") "0" ]
                            , valueAfter fresh [ frequency "daily", typeInto (id ++ "-interval") "2.5" ]
                            , valueAfter fresh [ frequency "daily", typeInto (id ++ "-interval") "2147483648" ]
                            ]
                        )
                    )
        , test "text that is not a number is not an interval, and nothing is guessed" <|
            \_ ->
                Expect.equal ( Ok Nothing, Ok (Just "Enter how often it repeats: a whole number, 1 or more.") )
                    ( valueAfter fresh [ frequency "daily", typeInto (id ++ "-interval") "abc" ]
                    , problemAfter fresh [ frequency "daily", typeInto (id ++ "-interval") "abc" ]
                    )
        , test "after with no number" <|
            \_ ->
                Expect.equal ( Ok Nothing, Ok (Just "Enter how many times it repeats: a whole number, 1 or more.") )
                    ( valueAfter fresh [ frequency "daily", ends "after", typeInto (id ++ "-count") "" ]
                    , problemAfter fresh [ frequency "daily", ends "after", typeInto (id ++ "-count") "" ]
                    )
        , test "on a date with no date" <|
            \_ ->
                Expect.equal ( Ok Nothing, Ok (Just "Choose the date it ends.") )
                    ( valueAfter fresh [ frequency "daily", ends "on" ]
                    , problemAfter fresh [ frequency "daily", ends "on" ]
                    )
        , test "the problem is in Norwegian too" <|
            \_ ->
                case run [ frequency "daily", ends "on" ] fresh of
                    Ok state ->
                        Expect.equal (Just "Velg datoen den slutter.")
                            (RecurrencePicker.problem state |> Maybe.map (RecurrencePicker.problemText Locale.nb))

                    Err message ->
                        Expect.fail message
        , test "a field that does not repeat has no problem even with a broken interval behind it" <|
            \_ ->
                Expect.equal (Ok Nothing)
                    (problemAfter fresh [ frequency "daily", typeInto (id ++ "-interval") "", frequency "once" ])
        , test "an empty interval is reported under the field once the user has left it" <|
            \_ ->
                case run [ frequency "daily", typeInto (id ++ "-interval") "", send [ Selector.id (id ++ "-interval") ] Event.blur ] fresh of
                    Ok state ->
                        query [] state
                            |> Query.find [ Selector.id (id ++ "-error") ]
                            |> Expect.all
                                [ Query.has [ Selector.text "Enter how often it repeats: a whole number, 1 or more." ]
                                , Query.hasNot [ Selector.attribute (Attr.attribute "role" "alert") ]
                                ]

                    Err message ->
                        Expect.fail message
        , test "text that is not a number is left to the number field, which has its own message" <|
            \_ ->
                case run [ frequency "daily", typeInto (id ++ "-interval") "abc", send [ Selector.id (id ++ "-interval") ] Event.blur ] fresh of
                    Ok state ->
                        Expect.all
                            [ Query.findAll [ Selector.id (id ++ "-error") ] >> Query.count (Expect.equal 0)
                            , Query.has [ Selector.id (id ++ "-interval-error") ]
                            ]
                            (query [] state)

                    Err message ->
                        Expect.fail message
        , test "the problem is not shown under the field before the number field was visited" <|
            \_ ->
                case run [ frequency "daily", ends "on" ] fresh of
                    Ok state ->
                        query [] state |> Query.hasNot [ Selector.text "Choose the date it ends." ]

                    Err message ->
                        Expect.fail message
        ]



-- setRule


setRuleTests : Test
setRuleTests =
    let
        loaded rule start =
            RecurrencePicker.setValue (Just rule) (RecurrencePicker.init id start)
    in
    describe "setRule"
        [ fuzz2 startFuzzer paramsFuzzer "value gives back the rule that was put in, whatever the start date" <|
            \start params ->
                case Reference.build start params of
                    Ok rule ->
                        -- a rule that ends before the start of the field has no value (see the end tests)
                        Expect.equal
                            (if endsBefore start params (date 2026 10 20) then
                                Nothing

                             else
                                Just rule
                            )
                            (RecurrencePicker.value (loaded rule (date 2026 10 20)))

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        , fuzz2 startFuzzer paramsFuzzer "and the same when the start date is the start of the rule" <|
            \start params ->
                case Reference.build start params of
                    Ok rule ->
                        Expect.equal (Just rule) (RecurrencePicker.value (loaded rule start))

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        , test "Nothing is a field that does not repeat" <|
            \_ ->
                Expect.equal Nothing
                    (RecurrencePicker.value (RecurrencePicker.setValue Nothing (run [ frequency "daily" ] fresh |> Result.withDefault fresh)))
        , test "a rule whose day the start does not give is shown as it is" <|
            \_ ->
                case Recurrence.rule (Recurrence.monthlyOnDay 15) [] of
                    Ok rule ->
                        query []
                            (loaded rule (date 2026 10 20))
                            |> Query.find [ Selector.id (id ++ "-by-group") ]
                            |> Query.has
                                [ Selector.text "On day 15 of the month"
                                , Selector.text "On day 20 of the month"
                                ]

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        , test "the skipped dates of the rule are kept when the user changes the rule" <|
            \_ ->
                case Recurrence.rule Recurrence.daily [ Recurrence.except [ date 2026 10 21 ] ] of
                    Ok rule ->
                        Expect.equal (Ok [ date 2026 10 21 ])
                            (run [ frequency "weekly" ] (loaded rule (date 2026 10 20))
                                |> Result.map (RecurrencePicker.value >> Maybe.map Recurrence.exceptions >> Maybe.withDefault [])
                            )

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        , test "the weekdays of a loaded rule are shown ticked" <|
            \_ ->
                case Recurrence.rule (Recurrence.weekly Mon [ Thu ]) [ Recurrence.every 2 ] of
                    Ok rule ->
                        let
                            state =
                                loaded rule (date 2026 10 19)
                        in
                        Expect.all
                            [ \_ -> Query.has [ Selector.checked True ] (query [] state |> Query.find [ Selector.id (id ++ "-weekdays") ])
                            , \_ -> Query.has [ Selector.checked True ] (query [] state |> Query.find [ Selector.id (id ++ "-weekdays-3") ])
                            , \_ -> Query.has [ Selector.checked False ] (query [] state |> Query.find [ Selector.id (id ++ "-weekdays-1") ])
                            ]
                            ()

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        ]



-- TEXT


textTests : Test
textTests =
    let
        summary attributes state =
            query attributes state |> Query.find [ Selector.id (id ++ "-summary") ]
    in
    describe "the sentence"
        [ test "says that the date does not repeat" <|
            \_ ->
                summary [] fresh |> Query.has [ Selector.text "Does not repeat" ]
        , test "describes the rule, as Klar.Recurrence does" <|
            \_ ->
                case run [ frequency "weekly", tick 4 True, typeInto (id ++ "-interval") "2" ] fresh of
                    Ok state ->
                        summary [] state |> Query.has [ Selector.text "Every 2 weeks on Tuesday and Thursday" ]

                    Err message ->
                        Expect.fail message
        , test "in Norwegian" <|
            \_ ->
                case run [ frequency "weekly", tick 4 True, typeInto (id ++ "-interval") "2" ] fresh of
                    Ok state ->
                        summary [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] state
                            |> Query.has [ Selector.text "Hver andre uke på tirsdag og torsdag" ]

                    Err message ->
                        Expect.fail message
        , test "is empty while the form is incomplete" <|
            \_ ->
                case run [ frequency "daily", typeInto (id ++ "-interval") "" ] fresh of
                    Ok state ->
                        summary [] state |> Query.hasNot [ Selector.containing [ Selector.text "Every" ] ]

                    Err message ->
                        Expect.fail message
        , test "the frequency choices are in Norwegian" <|
            \_ ->
                query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] fresh
                    |> Query.has [ Selector.text "Gjentas ikke", Selector.text "Daglig", Selector.text "Ukentlig", Selector.text "Månedlig", Selector.text "Årlig" ]
        , test "the interval has the right words: 1 week, 2 weeks, in both languages" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        query [] (runOrFresh [ frequency "weekly", typeInto (id ++ "-interval") "1" ] fresh)
                            |> Query.has [ Selector.text "Every", Selector.text "week" ]
                    , \_ ->
                        query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] (runOrFresh [ frequency "yearly", typeInto (id ++ "-interval") "2" ] fresh)
                            |> Query.has [ Selector.text "Hvert", Selector.text "år" ]
                    ]
                    ()
        ]



-- MARKUP


markupTests : Test
markupTests =
    let
        weekly =
            runOrFresh [ frequency "weekly" ] fresh
    in
    describe "markup"
        [ test "the field is a fieldset with a legend" <|
            \_ ->
                query [ RecurrencePicker.label "Standing order" ] fresh
                    |> Expect.all
                        [ Query.has [ Selector.tag "fieldset", Selector.id (id ++ "-fieldset") ]
                        , Query.find [ Selector.tag "legend" ] >> Query.has [ Selector.text "Standing order", Selector.id (id ++ "-label") ]
                        ]
        , test "without a label the legend is the built-in word, for screen readers only" <|
            \_ ->
                query [] fresh
                    |> Query.find [ Selector.tag "legend" ]
                    |> Query.has [ Selector.text "Repeat", Selector.class "klar-sr-only" ]
        , test "the choice of frequency is a radio group with a name, and its first radio has the id of the field" <|
            \_ ->
                query [] fresh
                    |> Query.find [ Selector.id (id ++ "-group") ]
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.attribute "role" "radiogroup"), Selector.attribute (Attr.attribute "aria-label" "Frequency") ]
                        , Query.findAll [ Selector.tag "input", Selector.attribute (Attr.type_ "radio") ] >> Query.count (Expect.equal 5)
                        ]
        , test "the five frequencies wrap onto a second line in a narrow column, and keep their words" <|
            \_ ->
                [ ".klar-recurrence .klar-segmented{flex-wrap: wrap}"
                , ".klar-recurrence .klar-segmented__item{flex: 0 0 auto}"
                , ".klar-recurrence .klar-segmented__label{overflow: visible;text-overflow: clip}"
                ]
                    |> List.map (\rule -> String.contains rule Css.rules)
                    |> Expect.equal [ True, True, True ]
        , test "the id of the field is on an input, so an error summary can move focus there" <|
            \_ ->
                query [] fresh
                    |> Query.find [ Selector.id id ]
                    |> Query.has [ Selector.tag "input" ]
        , test "the sentence is the only live region with aria-live" <|
            \_ ->
                query [] weekly
                    |> Query.findAll [ Selector.attribute (Attr.attribute "aria-live" "polite") ]
                    |> Query.count (Expect.equal 1)
        , test "and it is the sentence" <|
            \_ ->
                query [] weekly
                    |> Query.find [ Selector.attribute (Attr.attribute "aria-live" "polite") ]
                    |> Query.has [ Selector.id (id ++ "-summary") ]
        , test "the list of dates is not a live region" <|
            \_ ->
                query [] weekly
                    |> Query.find [ Selector.id (id ++ "-preview") ]
                    |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-live" "polite") ]
        , test "the hint and the error describe the group and exist" <|
            \_ ->
                query [ RecurrencePicker.hint "Pick a pattern", RecurrencePicker.error "Choose how it repeats" ] fresh
                    |> Expect.all
                        [ Query.find [ Selector.tag "fieldset" ]
                            >> Query.has [ Selector.attribute (Attr.attribute "aria-describedby" (id ++ "-hint " ++ id ++ "-error")) ]
                        , Query.find [ Selector.id (id ++ "-hint") ] >> Query.has [ Selector.text "Pick a pattern" ]
                        , Query.find [ Selector.id (id ++ "-error") ]
                            >> Expect.all [ Query.has [ Selector.text "Choose how it repeats" ], Query.hasNot [ Selector.attribute (Attr.attribute "role" "alert") ] ]
                        ]
        , test "the field is wrapped the same way with and without an error, so focus stays" <|
            \_ ->
                let
                    wrapped attributes =
                        query attributes fresh
                            |> Expect.all
                                [ Query.has [ Selector.class "klar-field" ]
                                , Query.children [ Selector.tag "fieldset" ] >> Query.count (Expect.equal 1)
                                ]
                in
                Expect.all
                    [ \_ -> wrapped []
                    , \_ -> wrapped [ RecurrencePicker.error "Choose how it repeats" ]
                    , \_ -> wrapped [ RecurrencePicker.label "Repeat" ]
                    ]
                    ()
        , test "the frequency control is the first part, with and without the other parts" <|
            \_ ->
                let
                    firstChild state =
                        query [] state
                            |> Query.find [ Selector.class "klar-recurrence__body" ]
                            |> Query.children []
                            |> Query.first
                            |> Query.has [ Selector.class "klar-segmented-field" ]
                in
                Expect.all
                    [ \_ -> firstChild fresh
                    , \_ -> firstChild weekly
                    , \_ -> firstChild (runOrFresh [ frequency "monthly", ends "on" ] fresh)
                    ]
                    ()
        , test "the parts keep their ids when the frequency changes" <|
            \_ ->
                let
                    has theId state =
                        query [] state |> Query.has [ Selector.id theId ]
                in
                Expect.all
                    [ \_ -> has (id ++ "-summary") fresh
                    , \_ -> has (id ++ "-summary") weekly
                    , \_ -> has (id ++ "-interval") weekly
                    , \_ -> has (id ++ "-interval") (runOrFresh [ frequency "yearly" ] fresh)
                    , \_ -> has (id ++ "-end") weekly
                    ]
                    ()
        , test "every control gets the size, the language and disabled of the field" <|
            \_ ->
                query [ RecurrencePicker.disabled True ] weekly
                    |> Query.findAll [ Selector.tag "input", Selector.disabled False ]
                    |> Query.count (Expect.equal 0)
        , test "a read-only field shows the label and the sentence and nothing to change" <|
            \_ ->
                let
                    state =
                        runOrFresh [ frequency "weekly" ] fresh

                    html =
                        query [ RecurrencePicker.readOnly True, RecurrencePicker.label "Repeat" ] state
                in
                Expect.all
                    [ Query.findAll [ Selector.tag "input" ] >> Query.count (Expect.equal 0)
                    , Query.findAll [ Selector.tag "button" ] >> Query.count (Expect.equal 0)
                    , Query.has [ Selector.text "Weekly on Tuesday", Selector.text "Repeat" ]
                    , Query.findAll [ Selector.attribute (Attr.attribute "aria-live" "polite") ] >> Query.count (Expect.equal 0)
                    ]
                    html
        , test "a read-only field that does not repeat says so" <|
            \_ ->
                query [ RecurrencePicker.readOnly True ] fresh
                    |> Query.has [ Selector.text "Does not repeat" ]
        , test "required marks the legend" <|
            \_ ->
                query [ RecurrencePicker.label "Repeat", RecurrencePicker.required ] fresh
                    |> Query.find [ Selector.tag "legend" ]
                    |> Query.has [ Selector.class "klar-field__required" ]
        ]



-- LOADED RULES, THE START DATE AND THE CHOICE OF THE DAY


loadedRuleTests : Test
loadedRuleTests =
    let
        loaded ruleResult start =
            case ruleResult of
                Ok rule ->
                    Ok (RecurrencePicker.setValue (Just rule) (RecurrencePicker.init id start))

                Err problem ->
                    Err (Recurrence.problemText Locale.en problem)

        valueOf ruleResult start steps =
            loaded ruleResult start
                |> Result.andThen (run steps)
                |> Result.map (RecurrencePicker.value >> Maybe.map Recurrence.toRRule)

        rrule ruleResult =
            ruleResult |> Result.map (Just << Recurrence.toRRule) |> Result.mapError (Recurrence.problemText Locale.en)
    in
    describe "loaded rules"
        [ test "every rule that Klar.Recurrence accepts can be shown: the largest interval and count" <|
            \_ ->
                let
                    ruleResult =
                        Recurrence.rule Recurrence.daily [ Recurrence.every 2147483647, Recurrence.ends (Recurrence.after 2147483647) ]
                in
                Expect.equal (rrule ruleResult) (valueOf ruleResult (date 2026 10 20) [])
        , test "an interval of 1000 and 100000 times" <|
            \_ ->
                let
                    ruleResult =
                        Recurrence.rule (Recurrence.weekly Tue []) [ Recurrence.every 1000, Recurrence.ends (Recurrence.after 100000) ]
                in
                Expect.equal (rrule ruleResult) (valueOf ruleResult (date 2026 10 20) [])
        , test "and they can be typed" <|
            \_ ->
                Expect.equal (built Recurrence.daily [ Recurrence.every 1000, Recurrence.ends (Recurrence.after 20000) ])
                    (valueAfter fresh [ frequency "daily", typeInto (id ++ "-interval") "1000", ends "after", typeInto (id ++ "-count") "20000" ])
        , test "one more than the largest number is not an interval of the field" <|
            \_ ->
                Expect.equal ( Ok Nothing, Ok (Just "Enter how often it repeats: a whole number, 1 or more.") )
                    ( valueAfter fresh [ frequency "daily", typeInto (id ++ "-interval") "2147483648" ]
                    , problemAfter fresh [ frequency "daily", typeInto (id ++ "-interval") "2147483648" ]
                    )
        , test "a monthly rule on the day of the start stays when the start moves" <|
            \_ ->
                let
                    ruleResult =
                        Recurrence.rule (Recurrence.monthlyOnDay 20) []

                    start =
                        date 2026 10 20
                in
                Expect.equal (rrule ruleResult)
                    (loaded ruleResult start
                        |> Result.map (RecurrencePicker.setStart (date 2026 10 21))
                        |> Result.map (RecurrencePicker.value >> Maybe.map Recurrence.toRRule)
                    )
        , test "a yearly rule on the date of the start stays when the start moves" <|
            \_ ->
                let
                    ruleResult =
                        Recurrence.rule (Recurrence.yearlyOnDate Oct 20) []
                in
                Expect.equal (rrule ruleResult)
                    (loaded ruleResult (date 2026 10 20)
                        |> Result.map (RecurrencePicker.setStart (date 2026 11 3))
                        |> Result.map (RecurrencePicker.value >> Maybe.map Recurrence.toRRule)
                    )
        , test "so does the n-th weekday of the start" <|
            \_ ->
                let
                    ruleResult =
                        Recurrence.rule (Recurrence.monthlyOnWeekday Recurrence.third Tue) []
                in
                Expect.equal (rrule ruleResult)
                    (loaded ruleResult (date 2026 10 20)
                        |> Result.map (RecurrencePicker.setStart (date 2026 11 3))
                        |> Result.map (RecurrencePicker.value >> Maybe.map Recurrence.toRRule)
                    )
        , test "the choice that follows the start still follows it" <|
            \_ ->
                Expect.equal (built (Recurrence.monthlyOnDay 21) [])
                    (run [ frequency "monthly" ] fresh
                        |> Result.map (RecurrencePicker.setStart (date 2026 10 21))
                        |> Result.map RecurrencePicker.value
                    )
        , test "the day of a loaded rule is listed once, with the choices that follow the start" <|
            \_ ->
                case Recurrence.rule (Recurrence.monthlyOnDay 20) [] of
                    Ok rule ->
                        query [] (RecurrencePicker.setValue (Just rule) fresh)
                            |> Query.find [ Selector.id (id ++ "-by-group") ]
                            |> Expect.all
                                [ Query.findAll [ Selector.class "klar-radio__label", Selector.text "On day 20 of the month" ] >> Query.count (Expect.equal 1)
                                , Query.findAll [ Selector.tag "input", Selector.attribute (Attr.type_ "radio") ] >> Query.count (Expect.equal 2)
                                , Query.findAll [ Selector.tag "input", Selector.checked True ] >> Query.count (Expect.equal 1)
                                ]

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        , fuzz3 startFuzzer paramsFuzzer startFuzzer "a loaded rule is never changed by setStart" <|
            \ruleStart params otherStart ->
                case Reference.build ruleStart params of
                    Ok rule ->
                        let
                            expected =
                                if endsBefore ruleStart params otherStart then
                                    Nothing

                                else
                                    Just rule
                        in
                        Expect.equal expected
                            (RecurrencePicker.init id (date 2026 10 20)
                                |> RecurrencePicker.setValue (Just rule)
                                |> RecurrencePicker.setStart otherStart
                                |> RecurrencePicker.value
                            )

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        ]


{-| Whether the rule of the case ends on a date before this start.
-}
endsBefore : Date -> Reference.Params -> Date -> Bool
endsBefore ruleStart params otherStart =
    case params.ending of
        Reference.EndOn offset ->
            Date.compare (Date.addDays offset ruleStart) otherStart == LT

        _ ->
            False


exactlyOneChecked : State -> Expect.Expectation
exactlyOneChecked state =
    query [] state
        |> Query.find [ Selector.id (id ++ "-by-group") ]
        |> Query.findAll [ Selector.tag "input", Selector.attribute (Attr.type_ "radio"), Selector.checked True ]
        |> Query.count (Expect.equal 1)


choiceTests : Test
choiceTests =
    let
        keys =
            Fuzz.oneOfValues [ "day", "nth", "last" ]

        frequencies =
            Fuzz.oneOfValues [ "monthly", "yearly" ]
    in
    describe "the choice of the day"
        [ test "the last Tuesday, then a start where it is no longer offered: one choice is still checked" <|
            \_ ->
                case run [ frequency "monthly", by "last" ] (from 2026 10 27) of
                    Ok state ->
                        Expect.all
                            [ \_ -> exactlyOneChecked (RecurrencePicker.setStart (date 2026 10 29) state)
                            , \_ -> exactlyOneChecked (RecurrencePicker.setStart (date 2026 11 4) state)
                            , \_ -> exactlyOneChecked (RecurrencePicker.setStart (date 2026 10 27) state)
                            ]
                            ()

                    Err message ->
                        Expect.fail message
        , test "a fifth weekday that was the last is shown as the n-th, which is the last" <|
            \_ ->
                case run [ frequency "monthly", by "last" ] (from 2026 10 27) of
                    Ok state ->
                        Expect.equal (built (Recurrence.monthlyOnWeekday Recurrence.last Thu) [])
                            (Ok (RecurrencePicker.value (RecurrencePicker.setStart (date 2026 10 29) state)))

                    Err message ->
                        Expect.fail message
        , fuzz3 startFuzzer startFuzzer (Fuzz.pair frequencies keys) "after any choice and any move of the start, exactly one choice is checked" <|
            \first second ( frequencyKey, choiceKey ) ->
                let
                    base =
                        run [ frequency frequencyKey ] (RecurrencePicker.init id first)
                            |> Result.withDefault (RecurrencePicker.init id first)

                    -- a choice that is not offered for this start date leaves the field as it is
                    state =
                        by choiceKey base |> Result.withDefault base
                in
                Expect.all
                    [ \_ -> exactlyOneChecked state
                    , \_ -> exactlyOneChecked (RecurrencePicker.setStart second state)
                    ]
                    ()
        , fuzz3 startFuzzer paramsFuzzer startFuzzer "and after a rule was loaded" <|
            \ruleStart params otherStart ->
                case Reference.build ruleStart params of
                    Ok rule ->
                        let
                            text =
                                Recurrence.toRRule rule

                            state =
                                RecurrencePicker.init id (date 2026 10 20)
                                    |> RecurrencePicker.setValue (Just rule)
                                    |> RecurrencePicker.setStart otherStart
                        in
                        if String.contains "FREQ=MONTHLY" text || String.contains "FREQ=YEARLY" text then
                            exactlyOneChecked state

                        else
                            Expect.pass

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        , fuzz2 startFuzzer frequencies "every choice of the day that is offered gives a rule of its own" <|
            \startDate frequencyKey ->
                case run [ frequency frequencyKey ] (RecurrencePicker.init id startDate) of
                    Ok state ->
                        rulesOfChoices state |> distinct |> Expect.equal True

                    Err message ->
                        Expect.fail message
        , fuzz3 startFuzzer paramsFuzzer startFuzzer "and so does the choice of a loaded rule" <|
            \ruleStart params otherStart ->
                case Reference.build ruleStart params of
                    Ok rule ->
                        RecurrencePicker.init id ruleStart
                            |> RecurrencePicker.setValue (Just rule)
                            |> RecurrencePicker.setStart otherStart
                            |> rulesOfChoices
                            |> distinct
                            |> Expect.equal True

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        , test "yearly from 30 April: the day, and no 'last day of April' that means the same" <|
            \_ ->
                case run [ frequency "yearly" ] (from 2027 4 30) of
                    Ok state ->
                        Expect.all
                            [ \_ -> query [] state |> Query.hasNot [ Selector.text "On the last day of April" ]
                            , \_ -> query [] state |> Query.has [ Selector.text "On 30 April" ]
                            , \_ -> byChoices state |> Query.count (Expect.equal 2)
                            ]
                            ()

                    Err message ->
                        Expect.fail message
        , test "yearly from 29 February: the day with its question, and no 'last day of February'" <|
            \_ ->
                case run [ frequency "yearly" ] (from 2024 2 29) of
                    Ok state ->
                        Expect.all
                            [ \_ -> query [] state |> Query.hasNot [ Selector.text "On the last day of February" ]
                            , \_ -> query [] state |> Query.has [ Selector.text "In years without 29 February" ]
                            ]
                            ()

                    Err message ->
                        Expect.fail message
        , test "a loaded yearly 29 February, from a start on 28 February, stands in the place of the last day of February" <|
            \_ ->
                let
                    state =
                        RecurrencePicker.init id (date 2027 2 28)
                            |> RecurrencePicker.setValue (Recurrence.rule (Recurrence.yearlyOnDate Feb 29) [] |> Result.toMaybe)
                in
                Expect.all
                    [ \_ -> query [] state |> Query.hasNot [ Selector.text "On the last day of February" ]
                    , \_ -> query [] state |> Query.has [ Selector.text "On 29 February" ]
                    , \_ -> byChoices state |> Query.count (Expect.equal 4)
                    , \_ -> exactlyOneChecked state
                    ]
                    ()
        , test "monthly from 30 April still offers the last day of the month next to the 30th" <|
            \_ ->
                case run [ frequency "monthly" ] (from 2027 4 30) of
                    Ok state ->
                        query [] state |> Query.has [ Selector.text "On day 30 of the month", Selector.text "On the last day of the month" ]

                    Err message ->
                        Expect.fail message
        , test "the last day of the month, then yearly from 30 April: the day is ticked, with the same rule" <|
            \_ ->
                case run [ frequency "monthly", byAmong [ "day", "nth", "last-day" ] "last-day", frequency "yearly" ] (from 2027 4 30) of
                    Ok state ->
                        Expect.all
                            [ \_ -> exactlyOneChecked state
                            , \_ -> RecurrencePicker.value state |> Expect.equal (Recurrence.rule (Recurrence.yearlyOnDate Apr 30) [] |> Result.toMaybe)
                            ]
                            ()

                    Err message ->
                        Expect.fail message
        ]


{-| The radio buttons of the choice of the day.
-}
byChoices : State -> Query.Multiple Msg
byChoices state =
    query [] state
        |> Query.findAll [ Selector.tag "input", Selector.attribute (Attr.name (id ++ "-by")) ]


{-| The rule of every choice of the day that is offered, picked one at a time
from the same state: only the rules the field can build.
-}
rulesOfChoices : State -> List Rule
rulesOfChoices state =
    List.range 0 4
        |> List.filterMap (\position -> byAt position state |> Result.toMaybe |> Maybe.andThen RecurrencePicker.value)


distinct : List a -> Bool
distinct list =
    case list of
        [] ->
            True

        first :: rest ->
            not (List.member first rest) && distinct rest



-- THE END BEFORE THE START


endBeforeStartTests : Test
endBeforeStartTests =
    let
        message =
            "The end date is before the start date."

        errorText state attributes =
            query attributes state |> Query.find [ Selector.id (id ++ "-error") ]
    in
    describe "an end date before the start date"
        [ test "typing one is a problem of the field, with no rule" <|
            \_ ->
                Expect.equal ( Ok Nothing, Ok (Just message) )
                    ( valueAfter fresh [ frequency "daily", ends "on", typeInto (id ++ "-until") "2026-10-01" ]
                    , problemAfter fresh [ frequency "daily", ends "on", typeInto (id ++ "-until") "2026-10-01" ]
                    )
        , test "the message is shown under the field, as plain text" <|
            \_ ->
                case run [ frequency "daily", ends "on", typeInto (id ++ "-until") "2026-10-01" ] fresh of
                    Ok state ->
                        errorText state []
                            |> Expect.all [ Query.has [ Selector.text message ], Query.hasNot [ Selector.attribute (Attr.attribute "role" "alert") ] ]

                    Err failure ->
                        Expect.fail failure
        , test "and in Norwegian" <|
            \_ ->
                case run [ frequency "daily", ends "on", typeInto (id ++ "-until") "2026-10-01" ] fresh of
                    Ok state ->
                        errorText state [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ]
                            |> Query.has [ Selector.text "Sluttdatoen er før startdatoen." ]

                    Err failure ->
                        Expect.fail failure
        , test "the start date itself is a fine end date" <|
            \_ ->
                Expect.equal (built Recurrence.daily [ Recurrence.ends (Recurrence.until (date 2026 10 20)) ])
                    (valueAfter fresh [ frequency "daily", ends "on", typeInto (id ++ "-until") "2026-10-20" ])
        , test "moving the start after the end date makes it a problem, and moving it back mends it" <|
            \_ ->
                case run [ frequency "daily", ends "on", typeInto (id ++ "-until") "2027-01-01" ] fresh of
                    Ok state ->
                        let
                            problemAt start =
                                RecurrencePicker.setStart start state
                                    |> RecurrencePicker.problem
                                    |> Maybe.map (RecurrencePicker.problemText Locale.en)
                        in
                        Expect.equal ( Nothing, Just message ) ( problemAt (date 2026 12 1), problemAt (date 2028 1 1) )

                    Err failure ->
                        Expect.fail failure
        , test "a rule that is loaded with such an end has no value and the problem" <|
            \_ ->
                case Recurrence.rule Recurrence.daily [ Recurrence.ends (Recurrence.until (date 2020 1 1)) ] of
                    Ok rule ->
                        let
                            state =
                                RecurrencePicker.setValue (Just rule) fresh
                        in
                        Expect.equal ( Nothing, Just message )
                            ( RecurrencePicker.value state
                            , RecurrencePicker.problem state |> Maybe.map (RecurrencePicker.problemText Locale.en)
                            )

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        , test "a rule that ends on its own start has a value" <|
            \_ ->
                case Recurrence.rule Recurrence.daily [ Recurrence.ends (Recurrence.until (date 2026 10 20)) ] of
                    Ok rule ->
                        Expect.equal (Just rule) (RecurrencePicker.value (RecurrencePicker.setValue (Just rule) fresh))

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        ]



-- SKIPPED DATES


skippedTests : Test
skippedTests =
    let
        loaded =
            case Recurrence.rule Recurrence.daily [ Recurrence.except [ date 2026 10 21, date 2026 10 22, date 2026 10 25 ] ] of
                Ok rule ->
                    RecurrencePicker.setValue (Just rule) fresh

                Err _ ->
                    fresh

        skipped state =
            RecurrencePicker.value state |> Maybe.map (Recurrence.exceptions >> List.map Date.toIso)

        removeButton dateText =
            [ Selector.id (id ++ "-skip-" ++ dateText) ]
    in
    describe "skipped dates"
        [ test "the dates of a loaded rule are listed, each as a tag with a button that removes it" <|
            \_ ->
                query [] loaded
                    |> Query.find [ Selector.class "klar-recurrence__skipped" ]
                    |> Expect.all
                        [ Query.has [ Selector.text "Skipped dates", Selector.text "21 October 2026", Selector.text "22 October 2026", Selector.text "25 October 2026" ]
                        , Query.findAll [ Selector.tag "button", Selector.attribute (Attr.attribute "aria-label" "Remove 21 October 2026") ] >> Query.count (Expect.equal 1)
                        , Query.has [ Selector.attribute (Attr.attribute "role" "group"), Selector.attribute (Attr.attribute "aria-labelledby" (id ++ "-skipped-title")) ]
                        ]
        , test "the group has the title it is named by" <|
            \_ ->
                query [] loaded
                    |> Query.find [ Selector.id (id ++ "-skipped-title") ]
                    |> Query.has [ Selector.text "Skipped dates" ]
        , test "the dates are in the sentence" <|
            \_ ->
                query [] loaded
                    |> Query.find [ Selector.id (id ++ "-summary") ]
                    |> Query.has [ Selector.text "Every day, except 3 dates" ]
        , test "a button removes its date" <|
            \_ ->
                Expect.equal (Ok (Just [ "2026-10-21", "2026-10-25" ]))
                    (send (removeButton "2026-10-22") Event.click loaded |> Result.map skipped)
        , test "the list and the sentence follow" <|
            \_ ->
                case send (removeButton "2026-10-22") Event.click loaded of
                    Ok state ->
                        Expect.all
                            [ Query.has [ Selector.text "Every day, except 2 dates" ]
                            , Query.find [ Selector.class "klar-recurrence__skipped" ] >> Query.hasNot [ Selector.text "22 October 2026" ]
                            ]
                            (query [] state)

                    Err failure ->
                        Expect.fail failure
        , test "Remove all takes them all out" <|
            \_ ->
                case send [ Selector.tag "button", Selector.containing [ Selector.text "Remove all" ] ] Event.click loaded of
                    Ok state ->
                        Expect.all
                            [ \_ -> Expect.equal (Just []) (skipped state)
                            , \_ -> query [] state |> Query.findAll [ Selector.class "klar-recurrence__skipped" ] |> Query.count (Expect.equal 0)
                            ]
                            ()

                    Err failure ->
                        Expect.fail failure
        , test "they stay when the frequency changes, also when they no longer fit" <|
            \_ ->
                case run [ frequency "weekly" ] loaded of
                    Ok state ->
                        Expect.all
                            [ \_ -> Expect.equal (Just [ "2026-10-21", "2026-10-22", "2026-10-25" ]) (skipped state)
                            , \_ -> query [] state |> Query.has [ Selector.text "21 October 2026" ]
                            , \_ -> query [] state |> Query.find [ Selector.id (id ++ "-summary") ] |> Query.has [ Selector.text "Weekly on Tuesday, except 3 dates" ]
                            ]
                            ()

                    Err failure ->
                        Expect.fail failure
        , test "there is no list for a rule without skipped dates, nor for a field that does not repeat" <|
            \_ ->
                Expect.all
                    [ \_ -> query [] (runOrFresh [ frequency "daily" ] fresh) |> Query.findAll [ Selector.class "klar-recurrence__skipped" ] |> Query.count (Expect.equal 0)
                    , \_ -> query [] (RecurrencePicker.setValue Nothing loaded) |> Query.findAll [ Selector.class "klar-recurrence__skipped" ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "setRule Nothing clears them" <|
            \_ ->
                Expect.equal Nothing (skipped (RecurrencePicker.setValue Nothing loaded))
        , test "in Norwegian" <|
            \_ ->
                query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] loaded
                    |> Query.find [ Selector.class "klar-recurrence__skipped" ]
                    |> Query.has
                        [ Selector.text "Datoer som hoppes over"
                        , Selector.text "21. oktober 2026"
                        , Selector.text "Fjern alle"
                        , Selector.attribute (Attr.attribute "aria-labelledby" (id ++ "-skipped-title"))
                        ]
        , test "a disabled field has no buttons to remove them" <|
            \_ ->
                query [ RecurrencePicker.disabled True ] loaded
                    |> Query.find [ Selector.class "klar-recurrence__skipped" ]
                    |> Query.findAll [ Selector.tag "button" ]
                    |> Query.count (Expect.equal 0)
        , test "a read-only field shows the sentence and no list" <|
            \_ ->
                query [ RecurrencePicker.readOnly True ] loaded
                    |> Expect.all
                        [ Query.has [ Selector.text "Every day, except 3 dates" ]
                        , Query.findAll [ Selector.class "klar-recurrence__skipped" ] >> Query.count (Expect.equal 0)
                        ]
        ]


wordsTests : Test
wordsTests =
    describe "Norwegian words of the form"
        [ test "the number of times is one time, or several" <|
            \_ ->
                Expect.all
                    [ \_ -> query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] (runOrFresh [ frequency "daily", ends "after", typeInto (id ++ "-count") "1" ] fresh) |> Query.find [ Selector.id (id ++ "-count") ] |> Query.has [ Selector.attribute (Attr.value "1") ]
                    , \_ -> query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] (runOrFresh [ frequency "daily", ends "after", typeInto (id ++ "-count") "1" ] fresh) |> Query.has [ Selector.text "gang" ]
                    , \_ -> query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] (runOrFresh [ frequency "daily", ends "after", typeInto (id ++ "-count") "2" ] fresh) |> Query.has [ Selector.text "ganger" ]
                    , \_ -> query [] (runOrFresh [ frequency "daily", ends "after", typeInto (id ++ "-count") "1" ] fresh) |> Query.has [ Selector.text "time" ]
                    ]
                    ()
        , test "the interval is read as a label: Hver [2] uke, Hvert [2] år" <|
            \_ ->
                Expect.all
                    [ \_ -> query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] (runOrFresh [ frequency "weekly", typeInto (id ++ "-interval") "2" ] fresh) |> Query.has [ Selector.text "Hver", Selector.text "uke" ]
                    , \_ -> query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] (runOrFresh [ frequency "yearly", typeInto (id ++ "-interval") "2" ] fresh) |> Query.has [ Selector.text "Hvert", Selector.text "år" ]
                    ]
                    ()
        , test "the sentence says Hvert annet år" <|
            \_ ->
                query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] (runOrFresh [ frequency "yearly", typeInto (id ++ "-interval") "2" ] fresh)
                    |> Query.find [ Selector.id (id ++ "-summary") ]
                    |> Query.has [ Selector.text "Hvert annet år 20. oktober" ]
        ]



-- THE NEXT DATES


previewTests : Test
previewTests =
    let
        dates attributes state =
            query attributes state
                |> Query.find [ Selector.id (id ++ "-preview") ]
                |> Query.findAll [ Selector.tag "time" ]

        titles state attributes =
            query attributes state |> Query.find [ Selector.id (id ++ "-preview") ]
    in
    describe "the next dates"
        [ test "five dates for a rule that goes on" <|
            \_ ->
                dates [] (runOrFresh [ frequency "daily" ] fresh)
                    |> Query.count (Expect.equal 5)
        , test "they are written as dates, with the weekday" <|
            \_ ->
                dates [] (runOrFresh [ frequency "weekly" ] fresh)
                    |> Query.first
                    |> Query.has [ Selector.text "Tuesday 20 October 2026", Selector.attribute (Attr.attribute "datetime" "2026-10-20") ]
        , test "and in Norwegian" <|
            \_ ->
                dates [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] (runOrFresh [ frequency "weekly" ] fresh)
                    |> Query.first
                    |> Query.has [ Selector.text "tirsdag 20. oktober 2026" ]
        , test "a rule that goes on says that there are more" <|
            \_ ->
                titles (runOrFresh [ frequency "daily" ] fresh) []
                    |> Query.has [ Selector.text "and more" ]
        , test "a rule that ends after three dates shows three and no more" <|
            \_ ->
                let
                    state =
                        runOrFresh [ frequency "daily", ends "after", typeInto (id ++ "-count") "3" ] fresh
                in
                Expect.all
                    [ \_ -> dates [] state |> Query.count (Expect.equal 3)
                    , \_ -> titles state [] |> Query.hasNot [ Selector.text "and more" ]
                    ]
                    ()
        , test "a rule with no dates says so" <|
            \_ ->
                -- 29 February, skipped in the years without it, every second year from an odd year
                case Recurrence.rule (Recurrence.yearlyOnDate Feb 29 |> Recurrence.skippingMissingDays) [ Recurrence.every 2 ] of
                    Ok rule ->
                        titles (RecurrencePicker.setValue (Just rule) (from 2025 2 1)) []
                            |> Expect.all
                                [ Query.has [ Selector.text "No dates match the rule." ]
                                , Query.findAll [ Selector.tag "time" ] >> Query.count (Expect.equal 0)
                                ]

                    Err problem ->
                        Expect.fail (Recurrence.problemText Locale.en problem)
        , test "the list starts at the start date, and says first" <|
            \_ ->
                titles (runOrFresh [ frequency "daily" ] fresh) []
                    |> Query.has [ Selector.text "First dates" ]
        , test "with today after the start the list starts at today and says next" <|
            \_ ->
                let
                    state =
                        runOrFresh [ frequency "daily" ] fresh
                in
                Expect.all
                    [ \_ -> titles state [ RecurrencePicker.settings (onDay (date 2026 11 2)) ] |> Query.has [ Selector.text "Next dates" ]
                    , \_ -> dates [ RecurrencePicker.settings (onDay (date 2026 11 2)) ] state |> Query.first |> Query.has [ Selector.text "2 November 2026" ]
                    ]
                    ()
        , test "there is no list while the form is incomplete or does not repeat" <|
            \_ ->
                Expect.all
                    [ \_ -> query [] fresh |> Query.findAll [ Selector.id (id ++ "-preview") ] |> Query.count (Expect.equal 0)
                    , \_ ->
                        query [] (runOrFresh [ frequency "daily", typeInto (id ++ "-interval") "" ] fresh)
                            |> Query.findAll [ Selector.id (id ++ "-preview") ]
                            |> Query.count (Expect.equal 0)
                    ]
                    ()
        ]



-- LOADED RULES, VALIDITY, NORWEGIAN WORDS


fixTests : Test
fixTests =
    let
        monthlyOn day =
            Recurrence.rule (Recurrence.monthlyOnDay day) [] |> Result.toMaybe

        loadedOn day startDate =
            RecurrencePicker.setValue (monthlyOn day) (RecurrencePicker.init id startDate)

        byOptions state =
            query [] state
                |> Query.findAll [ Selector.tag "input", Selector.attribute (Attr.name (id ++ "-by")) ]
    in
    describe "loaded rules, validity and Norwegian words"
        [ test "a loaded monthly day is offered once after the start moves to another month" <|
            \_ ->
                loadedOn 20 (date 2026 10 20)
                    |> RecurrencePicker.setStart (date 2026 11 20)
                    |> byOptions
                    |> Query.count (Expect.equal 2)
        , test "and the rule stays as it was loaded" <|
            \_ ->
                loadedOn 20 (date 2026 10 20)
                    |> RecurrencePicker.setStart (date 2026 11 20)
                    |> RecurrencePicker.value
                    |> Expect.equal (monthlyOn 20)
        , test "switched to yearly, a loaded monthly day takes the month of the start" <|
            \_ ->
                loadedOn 20 (date 2026 10 20)
                    |> RecurrencePicker.setStart (date 2026 11 20)
                    |> run [ frequency "yearly" ]
                    |> Result.map RecurrencePicker.value
                    |> Expect.equal (Ok (Recurrence.rule (Recurrence.yearlyOnDate Nov 20) [] |> Result.toMaybe))
        , test "after loading the 15th, the missing-day question starts at 'use the last day'" <|
            \_ ->
                loadedOn 15 (date 2026 10 15)
                    |> RecurrencePicker.setStart (date 2026 10 31)
                    |> run [ by "day" ]
                    |> Result.map
                        (\state ->
                            query [] state
                                |> Query.find [ Selector.tag "input", Selector.attribute (Attr.name (id ++ "-missing")), Selector.attribute (Attr.value "0") ]
                                |> Query.has [ Selector.attribute (Attr.checked True) ]
                        )
                    |> Result.withDefault (Expect.fail "the form did not take the steps")
        , test "isValid: a field that does not repeat is valid, an empty interval is not" <|
            \_ ->
                run [ frequency "daily", typeInto (id ++ "-interval") "" ] fresh
                    |> Result.map (\state -> ( RecurrencePicker.isValid fresh, RecurrencePicker.isValid state ))
                    |> Expect.equal (Ok ( True, False ))
        , test "isValid agrees with problem" <|
            \_ ->
                run [ frequency "weekly", ends "on" ] fresh
                    |> Result.map (\state -> ( RecurrencePicker.isValid state, RecurrencePicker.problem state == Nothing ))
                    |> Expect.equal (Ok ( False, False ))
        , test "Norwegian counts with an ordinal: Hver 2. uke" <|
            \_ ->
                run [ frequency "weekly", typeInto (id ++ "-interval") "2" ] fresh
                    |> Result.map (\state -> query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] state |> Query.has [ Selector.text ". uke" ])
                    |> Result.withDefault (Expect.fail "the form did not take the steps")
        , test "a start on the last day of a short month offers the last day of the month" <|
            \_ ->
                run [ frequency "monthly", byAmong [ "day", "nth", "last-day" ] "last-day" ] (from 2027 4 30)
                    |> Result.map RecurrencePicker.value
                    |> Expect.equal (Ok (monthlyOn 31))
        , test "which reads 'On the last day of the month', and in Norwegian too" <|
            \_ ->
                run [ frequency "monthly" ] (from 2027 4 30)
                    |> Result.map
                        (\state ->
                            Expect.all
                                [ \_ -> query [] state |> Query.has [ Selector.text "On the last day of the month" ]
                                , \_ -> query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] state |> Query.has [ Selector.text "Den siste dagen i måneden" ]
                                ]
                                ()
                        )
                    |> Result.withDefault (Expect.fail "the form did not take the steps")
        , test "yearly from 28 February it is the last day of February, the 29th in leap years" <|
            \_ ->
                run [ frequency "yearly", byAmong [ "day", "nth", "last", "last-day" ] "last-day" ] (from 2027 2 28)
                    |> Result.map RecurrencePicker.value
                    |> Expect.equal (Ok (Recurrence.rule (Recurrence.yearlyOnDate Feb 29) [] |> Result.toMaybe))
        , test "a start that is not the last day of its month has no such choice" <|
            \_ ->
                run [ frequency "monthly" ] fresh
                    |> Result.map (\state -> query [] state |> Query.hasNot [ Selector.text "On the last day of the month" ])
                    |> Result.withDefault (Expect.fail "the form did not take the steps")
        , test "and the plain unit for one: Hver uke" <|
            \_ ->
                run [ frequency "weekly" ] fresh
                    |> Result.map (\state -> query [ RecurrencePicker.settings (Settings.withLocale Locale.nb Settings.default) ] state |> Query.hasNot [ Selector.text ". uke" ])
                    |> Result.withDefault (Expect.fail "the form did not take the steps")
        ]


onDay : Date -> Settings.Settings
onDay day =
    Settings.default |> Settings.withZone Time.utc |> Settings.withNow (Date.toPosix Time.utc day)
