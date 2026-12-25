module FormFaultsTest exposing (suite)

import Copy.Exceptions as Exceptions
import Copy.Plan as Plan
import Dict
import Expect
import Klar.Date as Date
import Klar.Locale as Locale
import Klar.NumberInput as NumberInput
import Page.Import.Grid as ImportGrid
import Page.Import.Rows as Rows
import Test exposing (Test, describe, test)
import Ui.Refused as Refused


suite : Test
suite =
    describe "What the second tester of Fleet found (f2)"
        [ test "a refused number keeps its message through a message that leaves the value, the focus for one (f2-1)" <|
            \_ ->
                let
                    field =
                        NumberInput.init "km" |> NumberInput.setValue (Just 5)

                    refused =
                        Dict.fromList [ ( "odometerKm", "Too low." ), ( "note", "Why?" ) ]

                    after next =
                        Refused.settled NumberInput.value field next [ "odometerKm" ] refused |> Dict.keys
                in
                ( after (NumberInput.setValue (Just 5) field), after (NumberInput.setValue (Just 6) field) )
                    |> Expect.equal ( [ "note", "odometerKm" ], [ "note" ] )
        , test "the days, times and weights of an import read the same from the file and from the grid (f2-5)" <|
            \_ ->
                Expect.equal
                    ( List.map (ImportGrid.day >> Maybe.map Date.toIso) [ "17.12.2026", "7.1.2027", "2026-12-18", "31.02.2026", "soon" ]
                    , List.map Rows.timeText [ "08.00", "08:00" ]
                    , [ Rows.weightText Locale.nb "12.5", Rows.weightText Locale.en "12,5", Rows.weightText Locale.nb "x" ]
                    )
                    ( [ Just "2026-12-17", Just "2027-01-07", Just "2026-12-18", Nothing, Nothing ]
                    , [ "08:00", "08:00" ]
                    , [ "12,5", "12.5", "x" ]
                    )
        , test "one draft is checked, two are; and hours are t in Norwegian (f2-6)" <|
            \_ ->
                let
                    question locale drafts =
                        Plan.publishMessage locale { drafts = drafts, depot = "Bergen", day = "2026-12-17" }
                in
                [ question Locale.en 1 |> String.contains "1 draft route of Bergen on 2026-12-17 is checked"
                , question Locale.en 2 |> String.contains "2 draft routes of Bergen on 2026-12-17 are checked"
                , question Locale.nb 1 |> String.contains "publiseres hvis det er gyldig"
                , Exceptions.clock Locale.nb -6900 == "115 t over fristen"
                , Exceptions.clock Locale.en -6900 == "115 h over"
                ]
                    |> Expect.equal [ True, True, True, True, True ]
        ]
