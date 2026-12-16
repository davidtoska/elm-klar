module ChartHeatmapStateTest exposing (suite)

{-| `Chart.thresholds` on a heat map: cells colored by named zones, with the zone in
words in the tooltip, the data table, the legend and the trend note; and on a gauge
and a meter, the zone's name after the spoken value.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Chart.Config as Config
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.Theme exposing (Tone(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


cpu : Chart.Grid
cpu =
    Chart.grid
        { rows = [ "web-1", "web-2" ]
        , columns = [ "14:00", "14:05" ]
        , cells = [ [ Just 40, Just 93 ], [ Just 75, Nothing ] ]
        }


cpuStates : Chart.Attribute msg
cpuStates =
    Chart.thresholds
        [ { upTo = 90, label = "Warning", tone = Warning }
        , { upTo = 70, label = "OK", tone = Success }
        , { upTo = 100, label = "Critical", tone = Danger }
        ]


note : Query.Single msg -> Query.Single msg
note =
    Query.find [ Selector.tag "p", Selector.class "klar-sr-only" ]


suite : Test
suite =
    describe "Klar.Chart.thresholds"
        [ test "a cell takes the tone of its state instead of a scale step" <|
            \_ ->
                Chart.heatmap [ cpuStates ] cpu
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-chart__cell--state", Selector.class "klar-chart-t-danger" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ Selector.class "klar-chart__cell--state", Selector.class "klar-chart-t-warning" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ Selector.class "klar-chart__cell--state", Selector.class "klar-chart-t-success" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ Selector.class "klar-chart-h0" ] >> Query.count (Expect.equal 0)
                        ]
        , test "the keyboard tooltip says the value and the state" <|
            \_ ->
                Chart.heatmap [ Chart.unit "%", cpuStates ] cpu
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.attribute (Attr.attribute "data-keytip" "web-1 · 14:05: 93\u{00A0}%, Critical") ]
                    |> Query.count (Expect.equal 1)
        , test "the data table says the state" <|
            \_ ->
                Chart.heatmap [ cpuStates ] cpu
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "table" ]
                    |> Query.has [ Selector.text "93, Critical", Selector.text "40, OK", Selector.text "75, Warning" ]
        , test "the legend lists the states by name, in order of their limits" <|
            \_ ->
                Chart.heatmap [ cpuStates ] cpu
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "OK", Selector.text "Warning", Selector.text "Critical" ]
                        , Query.findAll [ Selector.class "klar-chart__scale" ] >> Query.count (Expect.equal 0)
                        ]
        , test "the trend note counts the cells of each state" <|
            \_ ->
                Chart.heatmap [ cpuStates ] cpu
                    |> Query.fromHtml
                    |> note
                    |> Query.has [ Selector.text "OK: 1 cell. Warning: 1 cell. Critical: 1 cell." ]
        , test "in Norwegian" <|
            \_ ->
                Chart.heatmap
                    [ Chart.settings (Settings.withLocale Locale.nb Settings.default)
                    , Chart.thresholds [ { upTo = 50, label = "Normal", tone = Success }, { upTo = 100, label = "Høy", tone = Danger } ]
                    ]
                    cpu
                    |> Query.fromHtml
                    |> note
                    |> Query.has [ Selector.text "Normal: 1 celle. Høy: 2 celler." ]
        , test "a value beyond the last limit is in the last state" <|
            \_ ->
                (Config.zoneFor (Config.configure [ Config.thresholds [ { upTo = 1, label = "Low", tone = Success }, { upTo = 2, label = "High", tone = Danger } ] ]) 5
                    |> Maybe.map .label
                )
                    |> Expect.equal (Just "High")
        , test "a limit that is not a number leaves its state out" <|
            \_ ->
                (Config.configure [ Config.thresholds [ { upTo = 0 / 0, label = "Odd", tone = Info }, { upTo = 2, label = "High", tone = Danger } ] ]).thresholds
                    |> List.map .label
                    |> Expect.equal [ "High" ]
        , test "a map of states alone: an empty valueFormat leaves the state alone in words" <|
            \_ ->
                Chart.heatmap
                    [ Chart.valueFormat (\_ -> "")
                    , Chart.thresholds [ { upTo = 0, label = "Up", tone = Success }, { upTo = 1, label = "Down", tone = Danger } ]
                    ]
                    (Chart.grid { rows = [ "api" ], columns = [ "14:00", "14:05" ], cells = [ [ Just 0, Just 1 ] ] })
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.attribute (Attr.attribute "data-keytip" "api · 14:05: Down") ]
                    |> Query.count (Expect.equal 1)
        , test "without thresholds the scale is used" <|
            \_ ->
                Chart.heatmap [] cpu
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__cell--state" ]
                    |> Query.count (Expect.equal 0)
        , test "a zone without a label adds no words and stays out of the legend and the note" <|
            \_ ->
                Chart.heatmap
                    [ Chart.thresholds [ { upTo = 70, label = "", tone = Success }, { upTo = 100, label = "Critical", tone = Danger } ] ]
                    cpu
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.attribute (Attr.attribute "data-keytip" "web-1 · 14:00: 40") ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ Selector.class "klar-chart__cell--state", Selector.class "klar-chart-t-success" ] >> Query.count (Expect.equal 1)
                        , note >> Query.has [ Selector.text "Critical: 2 cells." ]
                        , note >> Query.hasNot [ Selector.text ": 1 cell." ]
                        ]
        , test "a gauge says the name of the zone after its value" <|
            \_ ->
                Chart.gauge [ Chart.unit "%", zones ] 84
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (Attr.attribute "role" "meter") ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-valuetext" "84\u{00A0}%, High") ]
        , test "a meter says the name of the zone after its value, beyond the last limit the last zone" <|
            \_ ->
                Chart.meter [ zones ] 130
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (Attr.attribute "role" "meter") ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-valuetext" "130, Critical") ]
        , test "a gauge zone without a label says the value alone" <|
            \_ ->
                Chart.gauge [ Chart.thresholds [ { upTo = 100, label = " ", tone = Success } ] ] 40
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (Attr.attribute "role" "meter") ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-valuetext" "40") ]
        , test "a missing gauge value names no zone" <|
            \_ ->
                Chart.gauge [ zones ] (0 / 0)
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (Attr.attribute "role" "img") ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Gauge. No value") ]
        ]


zones : Chart.Attribute msg
zones =
    Chart.thresholds
        [ { upTo = 70, label = "Normal", tone = Success }
        , { upTo = 90, label = "High", tone = Warning }
        , { upTo = 100, label = "Critical", tone = Danger }
        ]
