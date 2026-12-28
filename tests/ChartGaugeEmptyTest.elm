module ChartGaugeEmptyTest exposing (suite)

{-| A gauge or meter with no value (`0 / 0`): never a zero in the lowest zone, and
the `emptyText` shown and spoken when the application gives one.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Theme exposing (Tone(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


zones : Chart.Attribute msg
zones =
    Chart.thresholds
        [ { upTo = 80, label = "Late", tone = Danger }
        , { upTo = 100, label = "On time", tone = Success }
        ]


suite : Test
suite =
    describe "a gauge with no value"
        [ test "the ring is the neutral track, not the light step of the lowest zone" <|
            \_ ->
                Chart.gauge [ zones ] (0 / 0)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-chart__gauge-arc--missing" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ Selector.class "klar-chart-t-danger" ] >> Query.count (Expect.equal 0)
                        ]
        , test "a measured value still takes its zone" <|
            \_ ->
                Chart.gauge [ zones ] 40
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-chart-t-danger" ] >> Query.count (Expect.atLeast 1)
                        , Query.findAll [ Selector.class "klar-chart__gauge-arc--missing" ] >> Query.count (Expect.equal 0)
                        ]
        , test "the empty text replaces the caption and is spoken" <|
            \_ ->
                Chart.gauge [ zones, Chart.centerCaption "on time", Chart.emptyText "No deliveries today" ] (0 / 0)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.attribute (Attr.attribute "role" "img"), Selector.attribute (Attr.attribute "aria-label" "on time. No deliveries today") ] >> Query.count (Expect.equal 1)
                        , Query.find [ Selector.class "klar-chart__center-caption" ] >> Query.has [ Selector.text "No deliveries today" ]
                        , Query.find [ Selector.class "klar-chart__center-value" ] >> Query.has [ Selector.text "–" ]
                        , Query.hasNot [ Selector.text "on time" ]
                        ]
        , test "a missing value is never announced as a number: no meter role, no aria-valuenow" <|
            \_ ->
                Expect.all
                    [ \html -> html |> Query.findAll [ Selector.attribute (Attr.attribute "role" "meter") ] |> Query.count (Expect.equal 0)
                    , \html -> html |> Query.findAll [ Selector.attribute (Attr.attribute "aria-valuenow" "0") ] |> Query.count (Expect.equal 0)
                    , \html -> html |> Query.findAll [ Selector.attribute (Attr.attribute "aria-label" "Gauge. No value") ] |> Query.count (Expect.equal 1)
                    ]
                    (Query.fromHtml (Chart.gauge [ zones ] (0 / 0)))
        , test "a missing meter value says so in Norwegian too, and no aria-valuenow" <|
            \_ ->
                Chart.meter [ zones, Chart.settings (Settings.withLocale Locale.nb Settings.default) ] (0 / 0)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.attribute (Attr.attribute "aria-label" "Måler. Ingen verdi") ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ Selector.attribute (Attr.attribute "aria-valuenow" "0") ] >> Query.count (Expect.equal 0)
                        ]
        , test "a measured value is still a meter with its value" <|
            \_ ->
                Chart.gauge [ zones ] 40
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.attribute (Attr.attribute "role" "meter"), Selector.attribute (Attr.attribute "aria-valuenow" "40") ]
                    |> Query.count (Expect.equal 1)
        , test "with a value the empty text is not shown" <|
            \_ ->
                Chart.gauge [ Chart.centerCaption "on time", Chart.emptyText "No deliveries today" ] 92
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "on time" ]
                        , Query.hasNot [ Selector.text "No deliveries today" ]
                        ]
        , test "gaugeRemote draws a missing value from loaded data the same way" <|
            \_ ->
                Chart.gaugeRemote [ zones, Chart.emptyText "No deliveries today" ]
                    (Remote.map (Maybe.withDefault (0 / 0)) (Remote.Loaded Nothing))
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-chart__gauge-arc--missing" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ Selector.attribute (Attr.attribute "role" "img"), Selector.attribute (Attr.attribute "aria-label" "Gauge. No deliveries today") ] >> Query.count (Expect.equal 1)
                        ]
        , test "a meter writes the empty text where its value would be" <|
            \_ ->
                Chart.meter [ zones, Chart.title "On time", Chart.emptyText "No deliveries today" ] (0 / 0)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.class "klar-meter__value" ] >> Query.has [ Selector.class "klar-meter__value--missing", Selector.text "No deliveries today" ]
                        , Query.findAll [ Selector.attribute (Attr.attribute "role" "img"), Selector.attribute (Attr.attribute "aria-label" "On time. No deliveries today") ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ Selector.class "klar-meter__marker" ] >> Query.count (Expect.equal 0)
                        ]
        ]
