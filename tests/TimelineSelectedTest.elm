module TimelineSelectedTest exposing (suite)

{-| `Timeline.selected` marks one event as the chosen one.
-}

import Expect
import Html.Attributes
import Klar.Timeline as Timeline
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


type Msg
    = Pick String


events : List (Timeline.Event Msg)
events =
    [ Timeline.event "a" (Time.millisToPosix 2000) "Order shipped" |> Timeline.withOnClick (Pick "a")
    , Timeline.event "b" (Time.millisToPosix 1000) "Order packed" |> Timeline.withOnClick (Pick "b")
    ]


viewWith : List (Timeline.Attribute Msg) -> Query.Single Msg
viewWith attributes =
    Timeline.view attributes events |> Query.fromHtml


suite : Test
suite =
    describe "Klar.Timeline selected"
        [ test "the chosen event has aria-current and the selected class" <|
            \_ ->
                viewWith [ Timeline.selected "b" ]
                    |> Query.findAll [ Selector.attribute (Html.Attributes.attribute "aria-current" "true") ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first
                            >> Query.has [ Selector.class "klar-timeline__item--selected", Selector.containing [ Selector.text "Order packed" ] ]
                        ]
        , test "no other event is marked" <|
            \_ ->
                viewWith [ Timeline.selected "b" ]
                    |> Query.findAll [ Selector.class "klar-timeline__item--selected" ]
                    |> Query.count (Expect.equal 1)
        , test "without selected, or with an unknown id, nothing is marked" <|
            \_ ->
                Expect.all
                    [ \_ -> viewWith [] |> Query.findAll [ Selector.class "klar-timeline__item--selected" ] |> Query.count (Expect.equal 0)
                    , \_ -> viewWith [ Timeline.selected "zzz" ] |> Query.findAll [ Selector.attribute (Html.Attributes.attribute "aria-current" "true") ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        ]
