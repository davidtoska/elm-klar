module SegmentedControlOptionIdTest exposing (suite)

{-| Every segment has an id of its own, `<id>-option-<index>`, whatever is chosen.
-}

import Expect
import Html exposing (Html)
import Json.Encode as Encode
import Klar.SegmentedControl as SegmentedControl
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Period
    = Day
    | Week
    | Month


label : Period -> String
label period =
    case period of
        Day ->
            "Day"

        Week ->
            "Week"

        Month ->
            "Month"


control : Period -> Html ()
control chosen =
    SegmentedControl.view
        [ SegmentedControl.label "Period"
        , SegmentedControl.id "period"
        , SegmentedControl.options
            [ SegmentedControl.option Day "Day"
            , SegmentedControl.option Week "Week"
            , SegmentedControl.option Month "Month"
            ]
        , SegmentedControl.selected chosen
        , SegmentedControl.onChange (always ())
        ]


suite : Test
suite =
    describe "Klar.SegmentedControl option ids"
        [ test "each segment has its own id" <|
            \_ ->
                control Week
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.id "period-option-0" ] >> Query.has [ Selector.text "Day" ]
                        , Query.find [ Selector.id "period-option-1" ] >> Query.has [ Selector.text "Week" ]
                        , Query.find [ Selector.id "period-option-2" ] >> Query.has [ Selector.text "Month" ]
                        ]
        , describe "the ids do not move with the selection"
            (List.map
                (\chosen ->
                    test ("with " ++ label chosen ++ " chosen") <|
                        \_ ->
                            control chosen
                                |> Query.fromHtml
                                |> Expect.all
                                    [ Query.findAll [ Selector.id "period-option-0" ] >> Query.count (Expect.equal 1)
                                    , Query.findAll [ Selector.id "period-option-1" ] >> Query.count (Expect.equal 1)
                                    , Query.findAll [ Selector.id "period-option-2" ] >> Query.count (Expect.equal 1)
                                    , Query.find [ Selector.id "period-option-2" ] >> Query.has [ Selector.text "Month" ]
                                    ]
                )
                [ Day, Week, Month ]
            )
        , test "the radio inside a segment id sends that segment's value" <|
            \_ ->
                SegmentedControl.view
                    [ SegmentedControl.id "period"
                    , SegmentedControl.options [ SegmentedControl.option Day "Day", SegmentedControl.option Week "Week" ]
                    , SegmentedControl.selected Day
                    , SegmentedControl.onChange identity
                    ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "period-option-1" ]
                    |> Query.find [ Selector.tag "input" ]
                    |> Event.simulate (Event.custom "change" (Encode.object []))
                    |> Event.expect Week
        ]
