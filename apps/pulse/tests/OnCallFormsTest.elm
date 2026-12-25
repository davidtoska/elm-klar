module OnCallFormsTest exposing (suite)

import Expect
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Locale as Locale
import Klar.Recurrence as Recurrence
import Page.PolicyForm as PolicyForm
import Page.ScheduleForm as ScheduleForm
import Test exposing (Test, describe, test)
import Time


{-| Monday 7 December 2026.
-}
monday : Date
monday =
    Date.fromIso "2026-12-07" |> Maybe.withDefault (Date.fromPosix Time.utc (Time.millisToPosix 0))


schedule : Recurrence.Pattern -> Date -> Result String ScheduleForm.Values
schedule pattern first =
    Recurrence.rule pattern []
        |> Result.mapError (Recurrence.problemText Locale.en)
        |> Result.map
            (\rule ->
                { name = "Payments primary"
                , team = 2
                , timeZone = "Europe/Oslo"
                , description = Just "First line."
                , layers =
                    [ { name = "Weekly", startsOn = first, handoff = { hour = 9, minute = 0 }, rule = rule, members = [ 6, 4, 5 ], endsOn = Nothing, from = Nothing, to = Nothing }
                    , { name = "Office hours", startsOn = first, handoff = { hour = 8, minute = 30 }, rule = rule, members = [ 4 ], endsOn = Just (Date.addDays 70 first), from = Just { hour = 8, minute = 0 }, to = Just { hour = 16, minute = 0 } }
                    ]
                }
            )


messages : ScheduleForm.Values -> List String
messages values =
    Form.init ScheduleForm.form |> ScheduleForm.fill values |> Form.problems Locale.en ScheduleForm.form |> List.map .message


refused : ScheduleForm.Values -> String -> Expect.Expectation
refused values words =
    messages values |> List.any (String.contains words) |> Expect.equal True


weekly : Recurrence.Pattern
weekly =
    Recurrence.weekly Time.Mon [ Time.Mon ]


withLayers : (ScheduleForm.Values -> ScheduleForm.Values) -> (ScheduleForm.Values -> Expect.Expectation) -> Expect.Expectation
withLayers change check =
    case schedule weekly monday of
        Ok values ->
            check (change values)

        Err problem ->
            Expect.fail problem


policy : PolicyForm.Values
policy =
    { name = "Payments"
    , team = 2
    , repeat = 2
    , levels =
        [ { wait = 5, target = "schedule", schedule = Just 1, person = Nothing }
        , { wait = 15, target = "user", schedule = Nothing, person = Just 5 }
        ]
    }


suite : Test
suite =
    describe "The on-call editors"
        [ test "a schedule with two layers survives the form, its people in their order" <|
            \_ -> withLayers identity (\values -> Check.roundTrip ScheduleForm.form ScheduleForm.fill values |> Expect.equal (Ok values))
        , test "a monthly repeat is refused at the row" <|
            \_ ->
                case schedule (Recurrence.monthlyOnDay 7) monday of
                    Ok values ->
                        refused values "daily or weekly"

                    Err problem ->
                        Expect.fail problem
        , test "a first day the repeat does not include is refused" <|
            \_ -> withLayers (\v -> { v | layers = List.map (\x -> { x | startsOn = Date.addDays 1 monday }) v.layers }) (\v -> refused v "does not include this day")
        , test "a last day before the first is refused" <|
            \_ -> withLayers (\v -> { v | layers = List.map (\x -> { x | endsOn = Just (Date.addDays -1 monday) }) v.layers }) (\v -> refused v "before the first day")
        , test "a daily window needs both its ends" <|
            \_ -> withLayers (\v -> { v | layers = List.map (\x -> { x | to = Nothing }) v.layers }) (\v -> refused v "both times")
        , test "a layer needs someone" <|
            \_ -> withLayers (\v -> { v | layers = List.map (\x -> { x | members = [] }) v.layers }) (messages >> List.length >> Expect.equal 2)
        , test "a new layer repeats every day, and one that does not repeat is told what a rotation is" <|
            \_ ->
                let
                    blank =
                        Form.init ScheduleForm.form

                    about state =
                        Form.problems Locale.en ScheduleForm.form state |> List.filter (.label >> String.endsWith "Repeat") |> List.map .message

                    once =
                        Form.rowFields (Form.fields ScheduleForm.form).layers blank |> List.foldl (\f -> Form.set f.rule Nothing) blank
                in
                Expect.equal ( [], [ "A rotation is daily or weekly. Choose Daily or Weekly." ] ) ( about blank, about once )
        , test "a new level's first field, which gets the focus, is who is paged" <|
            \_ ->
                let
                    blank =
                        Form.init PolicyForm.form
                in
                Form.rowFields (Form.fields PolicyForm.form).levels blank
                    |> List.foldl (\f -> Form.set f.wait Nothing >> Form.set f.target Nothing) blank
                    |> Form.problems Locale.en PolicyForm.form
                    |> List.map .label
                    |> List.filter (String.startsWith "Level 1")
                    |> Expect.equal [ "Level 1, Page", "Level 1, Wait (minutes)" ]
        , test "a policy with a schedule and a person survives the form" <|
            \_ -> Check.roundTrip PolicyForm.form PolicyForm.fill policy |> Expect.equal (Ok policy)
        , test "a level that pages a person needs the person" <|
            \_ ->
                { policy | levels = [ { wait = 5, target = "user", schedule = Just 1, person = Nothing } ] }
                    |> (\values -> Form.init PolicyForm.form |> PolicyForm.fill values |> Form.hasProblems PolicyForm.form)
                    |> Expect.equal True
        , test "a wait of 121 minutes is refused" <|
            \_ ->
                { policy | levels = [ { wait = 121, target = "schedule", schedule = Just 1, person = Nothing } ] }
                    |> (\values -> Form.init PolicyForm.form |> PolicyForm.fill values |> Form.hasProblems PolicyForm.form)
                    |> Expect.equal True
        ]
