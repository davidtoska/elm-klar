module ChartKeysTest exposing (suite)

{-| The keyboard path of Klar.Chart: one hidden radio per category, point, cell or
donut legend button, sharing one name (one Tab stop), named by the values in words;
the slots leave the Tab order; Enter and Space send `onSelect`, arrows never do; a
chart with one category has no radios.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Chart as Chart
import Klar.Chart.Config as Config
import Klar.Chart.Keys as Keys
import Klar.Date as Date
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Picked Int


ariaLabel : String -> Selector.Selector
ariaLabel text =
    Selector.attribute (Attr.attribute "aria-label" text)


keys : Query.Single msg -> Query.Multiple msg
keys =
    Query.findAll [ Selector.tag "input", Selector.class "klar-chart__key" ]


key : String -> Query.Single msg -> Query.Single msg
key label =
    Query.find [ Selector.tag "input", Selector.class "klar-chart__key", ariaLabel label ]


press : String -> Query.Single msg -> Event.Event msg
press name =
    Event.simulate (Event.custom "keydown" (Encode.object [ ( "key", Encode.string name ) ]))


bar : List (Chart.Attribute Msg) -> Html Msg
bar attributes =
    Chart.bar (Chart.categories [ "Oslo", "Bergen", "Trondheim" ] :: attributes)
        [ Chart.series "Late" [ 12, 4, 9 ] ]


suite : Test
suite =
    describe "Klar.Chart keyboard path"
        [ describe "markup"
            [ test "a radio per category, all of one group" <|
                \_ ->
                    bar []
                        |> Query.fromHtml
                        |> Expect.all
                            [ keys >> Query.count (Expect.equal 3)
                            , Query.findAll [ Selector.tag "input", Selector.attribute (Attr.type_ "radio") ] >> Query.count (Expect.equal 3)
                            ]
            , test "an id names the group, so the radios of two charts never mix" <|
                \_ ->
                    bar [ Chart.id "chart-a" ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__key", Selector.attribute (Attr.name "chart-a-keys") ]
                        |> Query.count (Expect.equal 3)
            , test "a radio is named by the category and its values in words" <|
                \_ ->
                    bar []
                        |> Query.fromHtml
                        |> Query.has [ Selector.class "klar-chart__key", ariaLabel "Bergen. Late: 4" ]
            , test "the values are said in the chart's language" <|
                \_ ->
                    Chart.bar
                        [ Chart.categories [ "Oslo", "Bergen" ]
                        , Chart.settings (Settings.withLocale Locale.nb Settings.default)
                        ]
                        [ Chart.series "Forsinket" [ 1.5, 2.25 ] ]
                        |> Query.fromHtml
                        |> Query.has [ Selector.class "klar-chart__key", ariaLabel "Oslo. Forsinket: 1,5" ]
            , test "the radios are outside any form, so Enter never submits one" <|
                \_ ->
                    bar [ Chart.id "chart-a" ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__key", Selector.attribute (Attr.attribute "form" "chart-a-keys-no-form") ]
                        |> Query.count (Expect.equal 3)
            , test "two charts without an id that differ only between their ends get two groups" <|
                \_ ->
                    let
                        groupOf tips =
                            (Keys.keys (Config.configure []) "bar" 3 (\() -> tips)).group
                    in
                    Expect.notEqual (groupOf [ "Oslo: 12", "Bergen: 4", "Trondheim: 9" ])
                        (groupOf [ "Oslo: 12", "Bergen: 5", "Trondheim: 9" ])
            , test "a legend's group follows the chart's id" <|
                \_ ->
                    Chart.donut [ Chart.id "sales", Chart.onSelect Picked ] [ Chart.segment "Shipped" 420, Chart.segment "Late" 30 ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__key", Selector.attribute (Attr.name "sales-legend-keys") ]
                        |> Query.count (Expect.equal 2)
            , test "with onSelect the group label says that arrows move and Enter selects" <|
                \_ ->
                    bar [ Chart.onSelect Picked, Chart.title "Late" ]
                        |> Query.fromHtml
                        |> Query.find [ Selector.class "klar-chart__frame" ]
                        |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Bar chart. Late. 1 series, 3 points. Arrow keys move, Enter selects") ]
            , test "without onSelect the group label has no hint" <|
                \_ ->
                    bar [ Chart.title "Late" ]
                        |> Query.fromHtml
                        |> Query.find [ Selector.class "klar-chart__frame" ]
                        |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Bar chart. Late. 1 series, 3 points") ]
            , test "with keys the plot is a group, also without onSelect" <|
                \_ ->
                    bar []
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ Selector.class "klar-chart__frame", Selector.attribute (Attr.attribute "role" "group") ]
                            , Query.hasNot [ Selector.attribute (Attr.attribute "role" "img") ]
                            ]
            , test "button slots leave the Tab order but stay for browse mode and touch" <|
                \_ ->
                    bar [ Chart.onSelect Picked ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.findAll [ Selector.tag "button", Selector.class "klar-chart__slot" ] >> Query.count (Expect.equal 3)
                            , Query.findAll
                                [ Selector.tag "button"
                                , Selector.class "klar-chart__slot"
                                , Selector.attribute (Attr.tabindex -1)
                                ]
                                >> Query.count (Expect.equal 3)
                            , Query.findAll
                                [ Selector.tag "button"
                                , Selector.attribute (Attr.attribute "aria-hidden" "true")
                                ]
                                >> Query.count (Expect.equal 0)
                            ]
            , test "plain slots leave the accessibility tree" <|
                \_ ->
                    bar []
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__slot", Selector.attribute (Attr.attribute "aria-hidden" "true") ]
                        |> Query.count (Expect.equal 3)
            , test "a slot without onSelect carries its tooltip for the keyboard" <|
                \_ ->
                    bar []
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__slot", Selector.attribute (Attr.attribute "data-keytip" "Bergen\nLate: 4") ]
                        |> Query.count (Expect.equal 1)
            , test "30 categories still have one group of 30 radios and no tabbable button" <|
                \_ ->
                    Chart.line
                        [ Chart.categories (List.map String.fromInt (List.range 1 30)), Chart.onSelect Picked ]
                        [ Chart.series "Orders" (List.map toFloat (List.range 1 30)) ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ keys >> Query.count (Expect.equal 30)
                            , Query.findAll [ Selector.tag "button", Selector.class "klar-chart__slot" ] >> Query.count (Expect.equal 30)
                            , Query.findAll [ Selector.tag "button", Selector.class "klar-chart__slot", Selector.attribute (Attr.tabindex -1) ]
                                >> Query.count (Expect.equal 30)
                            ]
            ]
        , describe "a single category"
            [ test "has no radio and stays a picture" <|
                \_ ->
                    Chart.bar [ Chart.categories [ "Oslo" ] ] [ Chart.series "Late" [ 12 ] ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ keys >> Query.count (Expect.equal 0)
                            , Query.has [ Selector.class "klar-chart__frame", Selector.attribute (Attr.attribute "role" "img") ]
                            ]
            , test "keeps its button in the Tab order" <|
                \_ ->
                    Chart.bar [ Chart.categories [ "Oslo" ], Chart.onSelect Picked ] [ Chart.series "Late" [ 12 ] ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ keys >> Query.count (Expect.equal 0)
                            , Query.findAll [ Selector.tag "button", Selector.attribute (Attr.tabindex -1) ] >> Query.count (Expect.equal 0)
                            , Query.findAll [ Selector.tag "button", ariaLabel "Oslo. Late: 12" ] >> Query.count (Expect.equal 1)
                            ]
            ]
        , describe "keys"
            [ test "Enter sends onSelect for the category under the keyboard" <|
                \_ ->
                    bar [ Chart.onSelect Picked ]
                        |> Query.fromHtml
                        |> key "Trondheim. Late: 9"
                        |> press "Enter"
                        |> Event.expect (Picked 2)
            , test "Space sends it too" <|
                \_ ->
                    bar [ Chart.onSelect Picked ]
                        |> Query.fromHtml
                        |> key "Oslo. Late: 12"
                        |> press " "
                        |> Event.expect (Picked 0)
            , test "a held Enter (a repeated keydown) sends nothing more" <|
                \_ ->
                    bar [ Chart.onSelect Picked ]
                        |> Query.fromHtml
                        |> key "Oslo. Late: 12"
                        |> Event.simulate (Event.custom "keydown" (Encode.object [ ( "key", Encode.string "Enter" ), ( "repeat", Encode.bool True ) ]))
                        |> Event.toResult
                        |> Expect.err
            , test "an arrow key never sends onSelect" <|
                \_ ->
                    bar [ Chart.onSelect Picked ]
                        |> Query.fromHtml
                        |> key "Oslo. Late: 12"
                        |> press "ArrowRight"
                        |> Event.toResult
                        |> Expect.err
            , test "without onSelect Enter sends nothing" <|
                \_ ->
                    bar []
                        |> Query.fromHtml
                        |> key "Oslo. Late: 12"
                        |> press "Enter"
                        |> Event.toResult
                        |> Expect.err
            , test "the pointer still clicks a slot" <|
                \_ ->
                    bar [ Chart.onSelect Picked ]
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "button", ariaLabel "Bergen. Late: 4" ]
                        |> Event.simulate Event.click
                        |> Event.expect (Picked 1)
            ]
        , describe "every kind"
            [ test "a line chart" <|
                \_ ->
                    Chart.line [ Chart.categories [ "Jan", "Feb", "Mar" ], Chart.onSelect Picked ] [ Chart.series "Orders" [ 3, 5, 4 ] ]
                        |> Query.fromHtml
                        |> key "Mar. Orders: 4"
                        |> press "Enter"
                        |> Event.expect (Picked 2)
            , test "a combo chart" <|
                \_ ->
                    Chart.combo [ Chart.categories [ "Jan", "Feb" ], Chart.onSelect Picked ]
                        [ Chart.series "Revenue" [ 80, 90 ] |> Chart.asBars, Chart.series "Margin" [ 12, 11 ] ]
                        |> Query.fromHtml
                        |> key "Feb. Revenue: 90. Margin: 11"
                        |> press "Enter"
                        |> Event.expect (Picked 1)
            , test "a scatter chart walks the points by their flat index" <|
                \_ ->
                    Chart.scatter [ Chart.onSelect Picked, Chart.xMin 0, Chart.xMax 100, Chart.yMin 0, Chart.yMax 100 ]
                        [ Chart.pointSeries "A" [ Chart.point 10 10, Chart.point 20 20 ]
                        , Chart.pointSeries "B" [ Chart.point 30 30 ]
                        ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ keys >> Query.count (Expect.equal 3)
                            , key "B. X: 30. Y: 30" >> press "Enter" >> Event.expect (Picked 2)
                            ]
            , test "a heat map walks the cells row by row" <|
                \_ ->
                    Chart.heatmap [ Chart.onSelect Picked ]
                        (Chart.grid
                            { rows = [ "Mon", "Tue" ]
                            , columns = [ "Morning", "Noon", "Evening" ]
                            , cells = [ [ Just 4, Just 9, Nothing ], [ Just 2, Just 10, Just 12 ] ]
                            }
                        )
                        |> Query.fromHtml
                        |> Expect.all
                            [ keys >> Query.count (Expect.equal 6)
                            , key "Tue · Noon: 10" >> press "Enter" >> Event.expect (Picked 4)
                            , Query.has [ Selector.class "klar-chart__key", ariaLabel "Mon · Evening: No value" ]
                            ]
            , test "a donut's legend buttons share one group" <|
                \_ ->
                    Chart.donut [ Chart.onSelect Picked ] [ Chart.segment "Shipped" 420, Chart.segment "Late" 30 ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ Selector.class "klar-chart__legend" ] >> keys >> Query.count (Expect.equal 2)
                            , Query.findAll [ Selector.class "klar-chart__legend-item--button", Selector.attribute (Attr.tabindex -1) ]
                                >> Query.count (Expect.equal 2)
                            , Query.findAll [ Selector.class "klar-chart__key" ] >> Query.index 1 >> press "Enter" >> Event.expect (Picked 1)
                            ]
            , test "a donut without onSelect has no keys: its legend is plain text" <|
                \_ ->
                    Chart.donut [] [ Chart.segment "Shipped" 420, Chart.segment "Late" 30 ]
                        |> Query.fromHtml
                        |> keys
                        |> Query.count (Expect.equal 0)
            ]
        , describe "Home, End, Page Up and Page Down never select, on any kind (the browser keeps the cursor)"
            (List.map
                (\( kind, html ) ->
                    test (kind ++ ": none of the four sends onSelect, on the first or the last radio") <|
                        \_ ->
                            let
                                radios =
                                    html |> Query.fromHtml |> keys

                                silent radio name =
                                    radio |> press name |> Event.toResult |> Expect.err
                            in
                            Expect.all
                                (List.concatMap
                                    (\name ->
                                        [ \_ -> silent (Query.first radios) name
                                        , \_ -> silent (Query.index -1 radios) name
                                        ]
                                    )
                                    [ "Home", "End", "PageUp", "PageDown" ]
                                    ++ [ \_ -> Query.first radios |> press "Enter" |> Event.toResult |> Expect.ok ]
                                )
                                ()
                )
                navigable
            )
        ]


{-| One chart of every kind that has the keyboard scrubber, all with `onSelect`: line,
bar, combo, scatter, a time axis, and a bucketed line of 3000 points.
-}
navigable : List ( String, Html Msg )
navigable =
    [ ( "line", Chart.line [ Chart.onSelect Picked, Chart.categories [ "Q1", "Q2", "Q3" ] ] [ Chart.series "Orders" [ 3, 5, 4 ] ] )
    , ( "bar", bar [ Chart.onSelect Picked ] )
    , ( "combo"
      , Chart.combo [ Chart.onSelect Picked, Chart.categories [ "Q1", "Q2", "Q3" ] ]
            [ Chart.series "Revenue" [ 120, 140, 90 ] |> Chart.asBars
            , Chart.series "Margin" [ 12, 15, 9 ] |> Chart.asLine
            ]
      )
    , ( "scatter"
      , Chart.scatter [ Chart.onSelect Picked ]
            [ Chart.pointSeries "A" [ Chart.point 1 2, Chart.point 3 4, Chart.point 5 1 ] ]
      )
    , ( "time axis"
      , Chart.line [ Chart.onSelect Picked, Chart.dates timeAxisDates ] [ Chart.series "Orders" [ 3, 5, 4, 6 ] ]
      )
    , ( "bucketed line"
      , Chart.line [ Chart.onSelect Picked ] [ Chart.series "Orders" (List.map (\i -> toFloat (modBy 7 i)) (List.range 0 2999)) ]
      )
    ]


{-| Dates that are not evenly spaced, so the line is placed on a real time axis.
-}
timeAxisDates : List Date.Date
timeAxisDates =
    [ ( 2026, 10, 1 ), ( 2026, 10, 2 ), ( 2026, 10, 9 ), ( 2026, 10, 30 ) ]
        |> List.filterMap (\( y, m, d ) -> Date.fromParts y m d)
