module Page.Gallery.DataDisplay.Charts exposing (Model, Msg, init, update, view)

{-| The chart section: line, bar, combo, scatter, heat map and donut charts, gauges and meters, sparklines,
and their loading, failed and empty states.
-}

import Html exposing (Html)
import Klar
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme exposing (Tone(..))
import Page.Gallery.DataDisplay.Pretend as Pretend
import Showcase.Config as Config
import Showcase.Doc as Doc
import Showcase.Fixture.Types as Types exposing (OrderStatus(..))
import Showcase.Options as Options
import Showcase.Sample as Sample
import Time



-- MODEL


{-| The examples whose "Try again" is on its way.
-}
type alias Model =
    { retrying : List String
    , picked : Maybe Int
    , pickedReading : Maybe Int
    }


type Msg
    = Retry String
    | RetryDone String
    | Focused
    | Picked Int
    | PickedReading Int


init : Model
init =
    { retrying = [], picked = Nothing, pickedReading = Nothing }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Retry example ->
            -- "Try again" is replaced by the skeleton: focus goes to the chart (its id).
            ( { model | retrying = example :: model.retrying }
            , Cmd.batch [ Pretend.later (RetryDone example), Klar.focus (chartId example) Focused ]
            )

        Focused ->
            ( model, Cmd.none )

        Picked index ->
            ( { model | picked = Just index }, Cmd.none )

        PickedReading index ->
            ( { model | pickedReading = Just index }, Cmd.none )

        RetryDone example ->
            ( { model | retrying = List.filter (\other -> other /= example) model.retrying }, Cmd.none )


chartId : String -> String
chartId example =
    "chart-retry-" ++ example



-- VIEW


view : Config.Config -> Locale -> Model -> Html Msg
view playground locale model =
    Doc.configuredSection playground
        [ "Chart" ]
        "Charts"
        "The charts are built from HTML and CSS: bars, markers and donut slices are elements, and only the lines and areas are SVG (a mask in the color of the series). They fill the width of their container, text and lines keep a fixed size, and every chart has a hidden data table for screen readers. Hold the pointer over a category to see the values. Colors are handed out to the series in a fixed order; pin a series to a color with withSlot to keep it when other series come and go."
        (lineExamples playground locale model
            ++ barExamples playground locale model
            ++ donutExamples playground locale
            ++ gaugeExamples playground locale
            ++ sparklineExamples playground locale model
            ++ comboExamples playground locale
            ++ scatterExamples playground locale
            ++ heatmapExamples playground locale
            ++ moreStateExamples playground locale model
            ++ stateExamples playground locale model
            ++ refreshingExamples playground locale
            ++ oldMoreExamples playground locale model
            ++ gaugeStateExamples playground locale model
        )


months : Locale -> List String
months locale =
    List.map (Locale.monthShort locale) (List.range 1 12)


{-| A smooth, repeatable curve, rounded to whole numbers.
-}
wave : Float -> Float -> Float -> Int -> Float
wave base amplitude phase i =
    toFloat (round (base + amplitude * sin (toFloat i * 0.62 + phase)))


twelve : Float -> Float -> Float -> List Float
twelve base amplitude phase =
    List.map (wave base amplitude phase) (List.range 0 11)



-- LINE


lineExamples : Config.Config -> Locale -> Model -> List (Html Msg)
lineExamples playground locale model =
    let
        -- a slow wave with noise, a peak at reading 6 201 and a dip at reading 2 501
        readings =
            List.range 0 9999
                |> List.map
                    (\i ->
                        if i == 6200 then
                            190

                        else if i == 2500 then
                            12

                        else
                            toFloat (round (100 + 30 * sin (toFloat i / 900) + 6 * sin (toFloat i * 1.7)))
                    )

        dense =
            List.range 0 364
                |> List.map (\i -> toFloat (round (60 + 25 * sin (toFloat i / 28) + 8 * sin (toFloat i / 3))))

        compactLine title values =
            Chart.line (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title title), Config.keep playground "Chart" "height" (Chart.height 150), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ])) values
    in
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Line chart with several series"
        , description = Just "A dashed line is a forecast or a target. The months that are not over yet are gaps in the line, not zeros. Each series also has its own marker shape, by palette slot (circle, square, diamond, triangle and so on), so colour is never the only cue: the lines stay apart in grayscale and for colour-blind readers."
        , code = Just """Chart.line [ Chart.title "Orders per month", Chart.categories months ]
    [ Chart.series "2025" [ 120, 180, 90, 220 ]
    , Chart.seriesMaybe "2026" [ Just 140, Just 200, Nothing, Nothing ]
    , Chart.series "Target" [ 280, 280, 280, 280 ] |> Chart.dashed |> Chart.withSlot 8
    ]"""
        }
        (Chart.line
            (Options.klarChart playground
                (List.concat
                    [ Config.keep playground "Chart" "title" (Chart.title "Orders per month")
                    , Config.keep playground "Chart" "description" (Chart.description "All warehouses")
                    , Config.keep playground "Chart" "categories" (Chart.categories (months locale))
                    , Config.keep playground "Chart" "height" (Chart.height 240)
                    , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
                    ]
                )
            )
            [ Chart.series "2024" (twelve 200 80 1.1)
            , Chart.series "2025" (twelve 240 90 0)
            , Chart.seriesMaybe "2026" (List.map Just (List.take 9 (twelve 260 100 0.4)) ++ [ Nothing, Nothing, Nothing ])
            , Chart.series "2023" (twelve 170 70 2.2)
            , Chart.series "Target" (List.repeat 12 280) |> Chart.dashed |> Chart.withSlot 8
            ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Meaning, markers and axis"
        , description = Just "A series that means good or bad says so with withTone: the status colors are reserved for that. points, includeZero and maxLabels adjust the markers, the value axis and the number of category labels."
        , code = Just """Chart.line
    [ Chart.title "Deliveries per week"
    , Chart.categories weeks
    , Chart.pointsOnHover
    , Chart.includeZero
    , Chart.maxLabels 6
    ]
    [ Chart.series "On time" onTime |> Chart.withTone Success
    , Chart.series "Late" late |> Chart.withTone Danger
    ]"""
        }
        (Chart.line
            (Options.klarChart playground
                (List.concat
                    [ Config.keep playground "Chart" "title" (Chart.title "Deliveries per week")
                    , Config.keep playground "Chart" "categories" (Chart.categories (List.range 1 26 |> List.map (\week -> "Week " ++ String.fromInt week)))
                    , Config.keep playground "Chart" "pointsOnHover" Chart.pointsOnHover
                    , Config.keep playground "Chart" "includeZero" Chart.includeZero
                    , Config.keep playground "Chart" "maxLabels" (Chart.maxLabels 6)
                    , Config.keep playground "Chart" "height" (Chart.height 200)
                    , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
                    ]
                )
            )
            [ Chart.series "On time" (List.map (wave 180 25 0) (List.range 0 25)) |> Chart.withTone Success
            , Chart.series "Late" (List.map (wave 22 8 1.5) (List.range 0 25)) |> Chart.withTone Danger
            ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Negative values and an area"
        , description = Just "The axis gets a zero line when the data crosses zero. The area is a light, transparent version of the color of the line."
        , code = Just "Chart.line [ Chart.area, Chart.unit \"MUSD\", Chart.categories months ] [ Chart.series \"Net result\" [ 12, 8, -4, -11 ] ]"
        }
        (Chart.line
            (Options.klarChart playground
                (List.concat
                    [ Config.keep playground "Chart" "title" (Chart.title "Net result per month")
                    , Config.keep playground "Chart" "unit" (Chart.unit "MUSD")
                    , Config.keep playground "Chart" "area" Chart.area
                    , Config.keep playground "Chart" "categories" (Chart.categories (months locale))
                    , Config.keep playground "Chart" "height" (Chart.height 200)
                    , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
                    ]
                )
            )
            [ Chart.series "Net result" [ 12, 8, -4, -11, -6, 3, 9, 14, 6, -2, -8, 5 ] ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Many points"
        , description = Just "365 values. The markers only show under the pointer, and the axis shows at most twelve names. The tooltip shows the day and the value."
        , code = Just "Chart.line [ Chart.area, Chart.categories days ] [ Chart.series \"Utilization\" values ]"
        }
        (Chart.line
            (Options.klarChart playground
                (List.concat
                    [ Config.keep playground "Chart" "title" (Chart.title "Warehouse utilization per day")
                    , Config.keep playground "Chart" "unit" (Chart.unit "%")
                    , Config.keep playground "Chart" "area" Chart.area
                    , Config.keep playground "Chart" "categories" (Chart.categories (List.range 1 365 |> List.map (\day -> "Day " ++ String.fromInt day)))
                    , Config.keep playground "Chart" "height" (Chart.height 200)
                    , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
                    ]
                )
            )
            [ Chart.series "Utilization" dense ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Samples every 5 minutes"
        , description = Just "times puts each value at its moment: the axis is to scale, with ticks on the clock (every 30 minutes here, the step grows with the span: 1, 5, 15, 30 minutes, 1, 2, 3, 6, 12 hours, then days) in the zone of the settings. The samples between 10:40 and 11:05 are missing, so the line has a hole of its true width, bridged by a dashed line. The tooltip, the arrow keys and the hidden table name each sample by its whole date and time. Timestamps from a server are read with Date.posixFromIso."
        , code = Just """Chart.line
    [ Chart.title "Requests per 5 minutes"
    , Chart.times (List.map .at samples)
    , Chart.settings model.settings
    ]
    [ Chart.series "Requests" (List.map .count samples) ]"""
        }
        (Chart.line
            (Options.klarChart playground
                (List.concat
                    [ Config.keep playground "Chart" "title" (Chart.title "Requests per 5 minutes")
                    , Config.keep playground "Chart" "description" (Chart.description "API gateway, 14 December, UTC")
                    , Config.keep playground "Chart" "times" (Chart.times (List.map .at fiveMinuteSamples))
                    , Config.keep playground "Chart" "height" (Chart.height 200)
                    , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withZone Time.utc (Settings.withLocale locale Settings.default)))
                    ]
                )
            )
            [ Chart.series "Requests" (List.map .count fiveMinuteSamples) ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Annotations: deploys on a time axis"
        , description = Just "annotations draws upright dotted markers at points of the horizontal axis, each with a short label: annotationAt for a moment on a times or dates axis (between samples when it falls between them), annotationOn for a category. Labels close together step down a row; past two thirds of the plot a label sits left of its line. The markers are hidden from screen readers, which hear each one in the summary before the data table (“Annotation: Deploy 2.4, at …”), and the arrow keys read it in the tooltip of the nearest sample."
        , code = Just """Chart.line
    [ Chart.title "Errors per 5 minutes"
    , Chart.times (List.map .at samples)
    , Chart.settings model.settings
    , Chart.annotations
        (List.map (\\d -> Chart.annotationAt d.at d.label) deploys)
    ]
    [ Chart.series "Errors" (List.map .errors samples) ]

-- on a chart with categories
Chart.annotations [ Chart.annotationOn "Mar" "Price change" ]"""
        }
        (Chart.line
            (Options.klarChart playground
                (List.concat
                    [ Config.keep playground "Chart" "title" (Chart.title "Requests per 5 minutes, with deploys")
                    , Config.keep playground "Chart" "times" (Chart.times (List.map .at fiveMinuteSamples))
                    , Config.keep playground "Chart" "height" (Chart.height 200)
                    , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withZone Time.utc (Settings.withLocale locale Settings.default)))
                    , Config.keep playground "Chart" "annotations" (Chart.annotations (List.map (\( minute, label ) -> Chart.annotationAt (sampleMoment minute) label) deploys))
                    ]
                )
            )
            [ Chart.series "Requests" (List.map .count fiveMinuteSamples) ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "10 000 points"
        , description = Just "Above 1 000 categories a line is drawn from 500 buckets: each bucket keeps its lowest and highest point, so the peak at reading 6 201 and the dip at reading 2 501 are still there. There are 500 slots for the pointer and the arrow keys instead of 10 000; each stands for one real reading (the first, the last, or the bucket's peak or dip), and its tooltip and onSelect name that reading. The value axis, the trend note and the data table use every value."
        , code = Just "Chart.line [ Chart.title \"Sensor readings\", Chart.onSelect PickedReading ] [ Chart.series \"Temperature\" readings ]"
        }
        (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ]))
            [ Chart.line
                (Options.klarChart playground
                    (List.concat
                        [ Config.keep playground "Chart" "title" (Chart.title "Sensor readings")
                        , Config.keep playground "Chart" "height" (Chart.height 200)
                        , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
                        , Config.keep playground "Chart" "onSelect" (Chart.onSelect PickedReading)
                        ]
                    )
                )
                [ Chart.series "Temperature" readings ]
            , Text.caption
                (case model.pickedReading of
                    Just index ->
                        "Picked: reading " ++ String.fromInt (index + 1)

                    Nothing ->
                        "Pick a reading"
                )
            ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Awkward data, line chart"
        , description = Just "One point, equal values, a gap in the middle, huge numbers, tiny decimals and no data. Nothing breaks, and the axes get sensible numbers."
        , code = Nothing
        }
        (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 300), Config.keep playground "Layout" "gap" (Layout.gap 6) ]))
            [ Chart.line (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title "One point"), Config.keep playground "Chart" "height" (Chart.height 150), Config.keep playground "Chart" "categories" (Chart.categories [ "Jan" ]), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ])) [ Chart.series "A" [ 42 ] ]
            , compactLine "All values equal" [ Chart.series "A" [ 5, 5, 5, 5, 5 ] ]
            , Chart.line (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title "Gap in the middle"), Config.keep playground "Chart" "height" (Chart.height 150), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ]))
                [ Chart.seriesMaybe "A" [ Just 3, Just 6, Nothing, Nothing, Just 4, Just 8, Just 7 ] ]
            , compactLine "Large numbers (billions)" [ Chart.series "Revenue" [ 1.2e9, 2.8e9, 2.1e9, 4.8e9, 3.9e9, 6.2e9 ] ]
            , compactLine "Even larger (trillions)" [ Chart.series "Value" [ 1.0e12, 3.2e12, 2.4e12, 4.8e12 ] ]
            , compactLine "Small decimals" [ Chart.series "Share" [ 0.0003, 0.0012, 0.0008, 0.0021, 0.0015 ] ]
            , compactLine "Only negative" [ Chart.series "Deviation" [ -42, -18, -30, -75, -60 ] ]
            , compactLine "Extreme numbers (1e15)" [ Chart.series "A" [ 1.0e15, -1.0e15, 0, 5.0e14 ] ]
            , compactLine "NaN and infinity become gaps" [ Chart.series "A" [ 1 / 0, 0 / 0, 5, 7 ], Chart.series "B" [ 2, 4, 1 / 0, 3 ] ]
            , Chart.line (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title "Empty"), Config.keep playground "Chart" "height" (Chart.height 150), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ])) []
            ]
        )
    ]


{-| The deploys of the annotation example: minutes after 08:00 UTC on 14 December 2026
and a label.
-}
deploys : List ( Int, String )
deploys =
    [ ( 62, "Deploy 2.4" ), ( 158, "Rollback" ), ( 190, "Deploy 2.4.1" ) ]


{-| The moment `minute` minutes after 08:00 UTC on 14 December 2026.
-}
sampleMoment : Int -> Time.Posix
sampleMoment minute =
    Date.fromParts 2026 12 14
        |> Maybe.map (Date.toPosix Time.utc)
        |> Maybe.withDefault (Time.millisToPosix 0)
        |> Time.posixToMillis
        |> (\start -> Time.millisToPosix (start + (8 * 60 + minute) * 60000))


{-| Four hours of samples every 5 minutes from 08:00 UTC on 14 December 2026, with the
samples from 10:40 to 11:05 missing (an outage).
-}
fiveMinuteSamples : List { at : Time.Posix, count : Float }
fiveMinuteSamples =
    let
        start =
            Date.fromParts 2026 12 14
                |> Maybe.map (Date.toPosix Time.utc)
                |> Maybe.withDefault (Time.millisToPosix 0)
                |> Time.posixToMillis
    in
    List.range 0 48
        |> List.filter (\i -> i < 32 || i > 37)
        |> List.map
            (\i ->
                { at = Time.millisToPosix (start + (8 * 60 + i * 5) * 60000)
                , count = toFloat (round (420 + 160 * sin (toFloat i / 8) + 35 * sin (toFloat i * 1.3)))
                }
            )



-- BAR


{-| The orders of every warehouse of the sample data, counted by what is happening
to them.
-}
warehouseRows : List { name : String, waiting : Int, shipped : Int, delivered : Int }
warehouseRows =
    List.map
        (\warehouse ->
            let
                mine =
                    List.filter (\order -> order.warehouse == warehouse.id) Sample.orders

                count statuses =
                    List.length (List.filter (\order -> List.member order.status statuses) mine)
            in
            { name = warehouse.name
            , waiting = count [ Draft, Confirmed, Picking ]
            , shipped = count [ Shipped ]
            , delivered = count [ Delivered ]
            }
        )
        Sample.warehouses


barExamples : Config.Config -> Locale -> Model -> List (Html Msg)
barExamples playground locale model =
    let
        quarters =
            [ "Q4 2024", "Q1 2025", "Q2 2025", "Q3 2025", "Q4 2025", "Q1 2026", "Q2 2026", "Q3 2026" ]

        areas =
            [ "Inbound dock and cross-docking area"
            , "Cold storage"
            , "Pallet racking, hall A"
            , "Small parts picking"
            , "Dangerous goods cage"
            , "Returns processing and refurbishment"
            , "Packing and labelling"
            , "Oversized goods yard"
            , "Quarantine and inspection"
            , "Mezzanine archive"
            ]

        utilization =
            [ 94, 88, 81, 79, 74, 69, 62, 55, 47, 31 ]

        small title attrs data =
            Chart.bar (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title title), Config.keep playground "Chart" "height" (Chart.height 160), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ]) ++ attrs) data
    in
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Grouped bar chart, with a click on a warehouse"
        , description = Just "Bars are 24 pixels wide at most, and rounded only at the end away from the axis. With Chart.onSelect every warehouse is a button: click it, or Tab to the chart, move with the arrow keys (the values show in a tooltip and a screen reader reads them) and press Enter. The whole chart is one Tab stop, and the arrow keys never select."
        , code = Just """Chart.bar
    [ Chart.title "Orders per warehouse"
    , Chart.categories warehouses
    , Chart.onSelect WarehousePicked
    ]
    [ Chart.series "Waiting" [ 120, 140, 110 ]
    , Chart.series "Shipped" [ 90, 85, 100 ]
    , Chart.series "Delivered" [ 250, 270, 240 ]
    ]"""
        }
        (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ]))
            [ Chart.bar
                (Options.klarChart playground
                    (List.concat
                        [ Config.keep playground "Chart" "title" (Chart.title "Orders per warehouse")
                        , Config.keep playground "Chart" "categories" (Chart.categories (List.map .name warehouseRows))
                        , Config.keep playground "Chart" "height" (Chart.height 240)
                        , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
                        , Config.keep playground "Chart" "onSelect" (Chart.onSelect Picked)
                        ]
                    )
                )
                [ Chart.series "Waiting" (List.map (.waiting >> toFloat) warehouseRows)
                , Chart.series "Shipped" (List.map (.shipped >> toFloat) warehouseRows)
                , Chart.series "Delivered" (List.map (.delivered >> toFloat) warehouseRows)
                ]
            , Text.caption
                (case model.picked |> Maybe.andThen (\index -> List.drop index warehouseRows |> List.head) of
                    Just row ->
                        "Picked: " ++ row.name

                    Nothing ->
                        "Pick a warehouse"
                )
            ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Bars with their data table"
        , description = Just "Chart.showTable draws the chart's own data table below the plot, for a plan or report that wants the numbers on the page. It is the same single table that is otherwise visually hidden, so a screen reader reads the numbers once."
        , code = Just """Chart.bar
    [ Chart.title "Orders per warehouse"
    , Chart.categories warehouses
    , Chart.showTable
    ]
    [ Chart.series "Waiting" [ 120, 140, 110 ] ]"""
        }
        (Chart.bar
            [ Chart.title "Orders per warehouse"
            , Chart.categories (List.map .name warehouseRows)
            , Chart.height 160
            , Chart.showTable
            , Chart.settings (Settings.withLocale locale Settings.default)
            ]
            [ Chart.series "Waiting" (List.map (.waiting >> toFloat) warehouseRows) ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Stacked, with totals"
        , description = Just "The parts are separated by a two pixel gap, not by a border. The number above a bar is the total."
        , code = Just """Chart.bar [ Chart.stacked, Chart.valueLabels, Chart.categories quarters ]
    [ Chart.series "Hardware" [ 310, 290, 330 ]
    , Chart.series "Electronics" [ 220, 240, 180 ]
    ]"""
        }
        (Chart.bar
            (Options.klarChart playground
                (List.concat
                    [ Config.keep playground "Chart" "title" (Chart.title "Revenue per quarter")
                    , Config.keep playground "Chart" "description" (Chart.description "Thousand USD")
                    , Config.keep playground "Chart" "categories" (Chart.categories quarters)
                    , Config.keep playground "Chart" "stacked" Chart.stacked
                    , Config.keep playground "Chart" "valueLabels" Chart.valueLabels
                    , Config.keep playground "Chart" "height" (Chart.height 260)
                    , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
                    ]
                )
            )
            [ Chart.series "Hardware" [ 310, 290, 330, 360, 340, 320, 350, 380 ]
            , Chart.series "Electronics" [ 220, 240, 180, 260, 250, 270, 210, 290 ]
            , Chart.series "Packaging" [ 140, 150, 160, 130, 170, 180, 150, 160 ]
            , Chart.series "Other" [ 40, 35, 50, 45, 30, 55, 48, 52 ]
            ]
        )
    , Doc.configuredExample playground
        [ "Chart", "Format" ]
        { title = "Horizontal, with long names"
        , description = Just "Names that do not fit are cut with “...” (the whole name is in the tooltip), and the height follows the number of categories. One series, so all the bars have the same color and there is no legend."
        , code = Just """Chart.bar
    [ Chart.horizontal
    , Chart.valueLabels
    , Chart.yMax 100
    , Chart.valueFormat (\\v -> Format.percent locale 0 (v / 100))
    , Chart.categories areas
    ]
    [ Chart.series "Utilization" values ]"""
        }
        (Chart.bar
            (Options.klarChart playground
                (List.concat
                    [ Config.keep playground "Chart" "title" (Chart.title "Utilization by area")
                    , Config.keep playground "Chart" "categories" (Chart.categories areas)
                    , Config.keep playground "Chart" "horizontal" Chart.horizontal
                    , Config.keep playground "Chart" "valueLabels" Chart.valueLabels
                    , Config.keep playground "Chart" "yMax" (Chart.yMax 100)
                    , Config.keep playground "Chart" "valueFormat" (Chart.valueFormat (\v -> Format.percent locale 0 (v / 100)))
                    , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
                    ]
                )
            )
            [ Chart.series "Utilization" utilization ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Awkward data, bar chart"
        , description = Just "Negative values go below the zero line, large numbers get short numbers on the axis, and there are single bars, many zeros and 40 categories. Hold the pointer over a bar, also the thin ones."
        , code = Nothing
        }
        (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 300), Config.keep playground "Layout" "gap" (Layout.gap 6) ]))
            [ small "Negative values"
                (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "categories" (Chart.categories (List.take 5 (months locale))) ]))
                [ Chart.series "In" [ 12, 8, -5, 15, -9 ], Chart.series "Out" [ -6, -14, 3, -8, 10 ] ]
            , small "Stacked with negatives"
                (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "categories" (Chart.categories [ "A", "B", "C", "D" ]), Config.keep playground "Chart" "stacked" Chart.stacked ]))
                [ Chart.series "Revenue" [ 30, 25, 40, 20 ], Chart.series "Cost" [ -12, -18, -9, -22 ] ]
            , small "One bar" (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "categories" (Chart.categories [ "Total" ]) ])) [ Chart.series "Count" [ 1284 ] ]
            , small "Large numbers"
                (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "categories" (Chart.categories [ "A", "B", "C", "D" ]) ]))
                [ Chart.series "Revenue" [ 4.2e12, 3.1e12, 5.6e12, 1.9e12 ] ]
            , small "Zeros and small values"
                (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "categories" (Chart.categories [ "a", "b", "c", "d", "e" ]) ]))
                [ Chart.series "n" [ 0, 0, 1, 0, 120 ] ]
            , small "40 categories"
                (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "categories" (Chart.categories (List.range 1 40 |> List.map String.fromInt)) ]))
                [ Chart.series "Value" (List.range 1 40 |> List.map (wave 50 30 0)) ]
            , small "Many series"
                (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "categories" (Chart.categories [ "X", "Y", "Z" ]) ]))
                (List.range 1 8
                    |> List.map (\i -> Chart.series ("Series " ++ String.fromInt i) [ toFloat (i * 3), toFloat (30 - i * 2), toFloat (i * i) ])
                )
            , Chart.bar (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title "Empty"), Config.keep playground "Chart" "height" (Chart.height 160), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ])) []
            ]
        )
    ]



-- DONUT


donutExamples : Config.Config -> Locale -> List (Html Msg)
donutExamples playground locale =
    let
        byStatus =
            Types.allOrderStatuses
                |> List.map
                    (\status ->
                        Chart.segment (Types.orderStatusLabel status)
                            (toFloat (List.length (List.filter (\order -> order.status == status) Sample.orders)))
                    )

        small title attrs segments =
            Chart.donut (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title title), Config.keep playground "Chart" "width" (Chart.width 132), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ]) ++ attrs) segments
    in
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Donut chart"
        , description = Just "The parts of one whole; it works best with six parts at most. The number in the middle is the total, unless you set something else. Hold the pointer over a part: the others fade and the tooltip shows the value and the share."
        , code = Just """Chart.donut [ Chart.centerCaption "orders" ]
    [ Chart.segment "Shipped" 420
    , Chart.segment "Picking" 310
    ]"""
        }
        (Chart.donut
            (Options.klarChart playground
                (List.concat
                    [ Config.keep playground "Chart" "title" (Chart.title "Orders by status")
                    , Config.keep playground "Chart" "centerCaption" (Chart.centerCaption "orders")
                    , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
                    ]
                )
            )
            byStatus
        )
    , Doc.configuredExample playground
        [ "Chart", "Format" ]
        { title = "Awkward data, donut chart"
        , description = Just "One whole part, twelve parts (the smallest are folded into “Other”), only zeros, microscopic parts and parts with a meaning (green, amber, red)."
        , code = Just """Chart.donut [ Chart.centerLabel "92%", Chart.centerCaption "on time" ]
    [ Chart.segment "On time" 92 |> Chart.segmentTone Success
    , Chart.segment "At risk" 5 |> Chart.segmentTone Warning
    , Chart.segment "Late" 3 |> Chart.segmentTone Danger
    ]"""
        }
        (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 330), Config.keep playground "Layout" "gap" (Layout.gap 6) ]))
            [ small "One whole part" [] [ Chart.segment "All" 100 ]
            , small "Twelve parts" [] (List.range 1 12 |> List.map (\i -> Chart.segment ("Part " ++ String.fromInt i) (toFloat (200 - i * 14))))
            , small "Only zeros" [] [ Chart.segment "A" 0, Chart.segment "B" 0 ]
            , small "Microscopic parts" [] [ Chart.segment "Main part" 9950, Chart.segment "Small" 30, Chart.segment "Smallest" 20 ]
            , small "Parts with a meaning"
                (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "centerLabel" (Chart.centerLabel (Format.percent locale 0 0.92)), Config.keep playground "Chart" "centerCaption" (Chart.centerCaption "on time") ]))
                [ Chart.segment "On time" 92 |> Chart.segmentTone Success
                , Chart.segment "At risk" 5 |> Chart.segmentTone Warning
                , Chart.segment "Late" 3 |> Chart.segmentTone Danger
                ]
            , small "Large numbers" [] [ Chart.segment "A" 4.2e12, Chart.segment "B" 3.1e12 ]
            ]
        )
    ]



-- GAUGE AND METER


gaugeExamples : Config.Config -> Locale -> List (Html Msg)
gaugeExamples playground locale =
    let
        zones =
            [ { upTo = 70, label = Locale.pick locale { en = "Normal", nb = "Normal" }, tone = Success }
            , { upTo = 90, label = Locale.pick locale { en = "High", nb = "Høy" }, tone = Warning }
            , { upTo = 100, label = Locale.pick locale { en = "Critical", nb = "Kritisk" }, tone = Danger }
            ]

        gauge title value attrs =
            Chart.gauge (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title title), Config.keep playground "Chart" "width" (Chart.width 190), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ]) ++ attrs) value

        meter title value attrs =
            Chart.meter (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title title), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ]) ++ attrs) value
    in
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Gauge"
        , description = Just "The zone the value falls in colors the arc, and screen readers hear the zone's name after the value (“84 %, High”). The light track is a lighter step of the same color, so the state can be read along the whole arc. Values outside the scale are clipped. A value the application does not have is written as 0 / 0 (never 0): the ring is the neutral track, the middle shows a dash, and emptyText says why under it and to screen readers (without it they hear “No value”). Give such a gauge a title."
        , code = Just """Chart.gauge
    [ Chart.range 0 100
    , Chart.thresholds
        [ { upTo = 70, label = "Normal", tone = Success }
        , { upTo = 90, label = "High", tone = Warning }
        , { upTo = 100, label = "Critical", tone = Danger }
        ]
    ]
    84

-- a missing value: 0 / 0, not 0
Chart.gauge [ Chart.title "On time", Chart.emptyText "No deliveries today" ] (0 / 0)"""
        }
        (Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 8), Config.keep playground "Layout" "wrap" Layout.wrap, Config.keep playground "Layout" "alignStart" Layout.alignStart ]))
            [ gauge "Low" 35 (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "thresholds" (Chart.thresholds zones), Config.keep playground "Chart" "unit" (Chart.unit "%"), Config.keep playground "Chart" "centerCaption" (Chart.centerCaption "Utilization") ]))
            , gauge "High" 84 (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "thresholds" (Chart.thresholds zones), Config.keep playground "Chart" "unit" (Chart.unit "%"), Config.keep playground "Chart" "centerCaption" (Chart.centerCaption "Utilization") ]))
            , gauge "Critical" 97 (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "thresholds" (Chart.thresholds zones), Config.keep playground "Chart" "unit" (Chart.unit "%"), Config.keep playground "Chart" "centerCaption" (Chart.centerCaption "Utilization") ]))
            , gauge "On time" (0 / 0) (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "emptyText" (Chart.emptyText (Locale.pick locale { en = "No deliveries today", nb = "Ingen leveranser i dag" })) ]))
            , gauge "Another scale" 150 (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "range" (Chart.range 0 200), Config.keep playground "Chart" "centerCaption" (Chart.centerCaption "Orders") ]))
            , gauge "Outside the scale" 130 (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "thresholds" (Chart.thresholds zones), Config.keep playground "Chart" "centerCaption" (Chart.centerCaption "Clipped") ]))
            ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Meter"
        , description = Just "The value as a marker on a scale with zones. Use it when the value is read against a limit."
        , code = Just "Chart.meter [ Chart.title \"Warehouse utilization\", Chart.thresholds zones ] 84"
        }
        (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 260), Config.keep playground "Layout" "gap" (Layout.gap 6) ]))
            [ meter "Warehouse utilization" 84 (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "thresholds" (Chart.thresholds zones), Config.keep playground "Chart" "unit" (Chart.unit "%") ]))
            , meter "Delivery time (days)" 8 (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "range" (Chart.range 0 30), Config.keep playground "Chart" "thresholds" (Chart.thresholds [ { upTo = 14, label = Locale.pick locale { en = "On time", nb = "I tide" }, tone = Success }, { upTo = 21, label = Locale.pick locale { en = "Late", nb = "Sen" }, tone = Warning }, { upTo = 30, label = Locale.pick locale { en = "Very late", nb = "Svært sen" }, tone = Danger } ]) ]))
            , meter "Without zones" 40 []
            , meter "Below the scale" -5 (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "thresholds" (Chart.thresholds zones) ]))
            ]
        )
    ]



-- SPARKLINE


sparklineExamples : Config.Config -> Locale -> Model -> List (Html Msg)
sparklineExamples playground locale model =
    let
        cell label attrs values =
            Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 1) ]))
                [ Text.caption label
                , Chart.sparkline (Chart.ariaLabel label :: Chart.settings (Settings.withLocale locale Settings.default) :: attrs) values
                ]

        remoteCell label data =
            remoteCellWith label [] data

        remoteCellWith label extra data =
            Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 1) ]))
                [ Text.caption label
                , Chart.sparklineRemote (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "ariaLabel" (Chart.ariaLabel label), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ]) ++ extra) data
                ]

        trend =
            [ 3, 5, 4, 8, 7, 9, 12 ]
    in
    [ Doc.configuredExample playground
        [ "Chart", "Remote" ]
        { title = "Sparkline"
        , description = Just "A small trend without axes, with a dot on the last value. It takes the width it is given. It has no title, so give it an ariaLabel that says what it shows."
        , code = Just "Chart.sparkline [ Chart.ariaLabel \"Orders, last 7 days\", Chart.area, Chart.width 120 ] [ 3, 5, 4, 8, 7, 9, 12 ]"
        }
        (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 150), Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
            [ cell "Rising" (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "area" Chart.area ])) [ 3, 5, 4, 8, 7, 9, 12, 11, 15 ]
            , cell "Falling" (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "tone" (Chart.tone Danger) ])) [ 20, 18, 19, 14, 15, 9, 8 ]
            , cell "Flat" [] [ 5, 5, 5, 5, 5 ]
            , cell "Negative values" (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "area" Chart.area, Config.keep playground "Chart" "tone" (Chart.tone Warning) ])) [ -5, -9, -2, -14, -8, -3 ]
            , cell "One point" [] [ 42 ]
            , cell "Empty" [] []
            , remoteCell "Loading" Remote.Loading
            , remoteCellWith "Failed"
                [ Chart.id (chartId "spark-failed"), Chart.onRetry (Retry "spark-failed") ]
                (Pretend.down locale (List.member "spark-failed" model.retrying))
            , remoteCell "Empty answer" (Remote.Loaded [])
            , remoteCell "Data" (Remote.Loaded trend)
            , remoteCell "Refreshing" (Pretend.refreshing trend)
            , remoteCellWith "Old data"
                [ Chart.id (chartId "spark-old"), Chart.onRetry (Retry "spark-old") ]
                (Pretend.old (List.member "spark-old" model.retrying) trend)
            , cell "Large, 120 pixels" (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "width" (Chart.width 120), Config.keep playground "Chart" "height" (Chart.height 44), Config.keep playground "Chart" "area" Chart.area ])) (List.range 0 40 |> List.map (wave 50 20 0))
            , cell "Large numbers" [] [ 1.0e12, 3.0e12, 2.0e12, 5.0e12 ]
            ]
        )
    ]



-- LOADING, FAILED AND EMPTY


stateExamples : Config.Config -> Locale -> Model -> List (Html Msg)
stateExamples playground locale model =
    let
        row example kind empty =
            Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 280), Config.keep playground "Layout" "gap" (Layout.gap 5) ]))
                [ kind [] Remote.Loading
                , kind
                    (Options.klarChart playground
                        (List.concat
                            [ Config.keep playground "Chart" "id" (Chart.id (chartId example))
                            , Config.keep playground "Chart" "onRetry" (Chart.onRetry (Retry example))
                            ]
                        )
                    )
                    (Pretend.down locale (List.member example model.retrying))
                , kind (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "emptyText" (Chart.emptyText "No orders in this period") ])) (Remote.Loaded empty)
                ]
    in
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Loading, failed and empty"
        , description = Just "Every chart from a Remote (lineRemote, barRemote, donutRemote, ...) shows a skeleton of the right height while it loads, a short message with “Try again” when it failed, and an empty state when there is no data. Here the backend is down on purpose: “Try again” loads for a moment and fails again."
        , code = Just """Chart.lineRemote [ Chart.onRetry Reload ]
    (Remote.map (\\days -> Chart.byDate (List.map .day days) [ Chart.series "Visits" (List.map .count days) ]) model.visits)

Chart.barRemote [ Chart.onRetry Reload, Chart.id "visits" ] (Remote.Failed problem)

Chart.donut [ Chart.emptyText "No data" ] []"""
        }
        (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 6) ]))
            [ row "line" (\attrs data -> Chart.lineRemote (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title "Line"), Config.keep playground "Chart" "height" (Chart.height 120), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ]) ++ attrs) data) (Chart.byCategory [] [])
            , row "bar" (\attrs data -> Chart.barRemote (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title "Bars"), Config.keep playground "Chart" "height" (Chart.height 120), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ]) ++ attrs) data) (Chart.byCategory [] [])
            , row "donut" (\attrs data -> Chart.donutRemote (Options.klarChart playground (List.concat [ Config.keep playground "Chart" "title" (Chart.title "Donut"), Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default)) ]) ++ attrs) data) []
            ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Old data: a refresh failed"
        , description = Just "When a refresh fails, the chart keeps the data it had, with the time it was loaded and “Try again”. The same holds for every Remote chart; a line and a bar chart are shown. “Try again” refreshes for a moment and fails again."
        , code = Just "Chart.lineRemote [ Chart.onRetry Reload ]\n    (Remote.refreshWith previous (Err (Remote.problem Remote.network)) now)"
        }
        (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 280), Config.keep playground "Layout" "gap" (Layout.gap 5) ]))
            [ Chart.lineRemote
                (Options.klarChart playground
                    (List.concat
                        [ Config.keep playground "Chart" "title" (Chart.title "Line")
                        , Config.keep playground "Chart" "height" (Chart.height 120)
                        , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
                        , Config.keep playground "Chart" "id" (Chart.id (chartId "old-line"))
                        , Config.keep playground "Chart" "onRetry" (Chart.onRetry (Retry "old-line"))
                        ]
                    )
                )
                (Pretend.old (List.member "old-line" model.retrying) oldData)
            , Chart.barRemote
                (Options.klarChart playground
                    (List.concat
                        [ Config.keep playground "Chart" "title" (Chart.title "Bars")
                        , Config.keep playground "Chart" "height" (Chart.height 120)
                        , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
                        , Config.keep playground "Chart" "id" (Chart.id (chartId "old-bar"))
                        , Config.keep playground "Chart" "onRetry" (Chart.onRetry (Retry "old-bar"))
                        ]
                    )
                )
                (Pretend.old (List.member "old-bar" model.retrying) oldData)
            ]
        )
    ]


oldData : Chart.Data
oldData =
    Chart.byCategory [ "Mon", "Tue", "Wed", "Thu" ] [ Chart.series "Orders" [ 4, 7, 5, 9 ] ]



-- COMBO, SCATTER AND HEAT MAP


common : Config.Config -> Locale -> Int -> String -> List (Chart.Attribute Msg)
common playground locale height title =
    Options.klarChart playground
        (List.concat
            [ Config.keep playground "Chart" "title" (Chart.title title)
            , Config.keep playground "Chart" "height" (Chart.height height)
            , Config.keep playground "Chart" "settings" (Chart.settings (Settings.withLocale locale Settings.default))
            ]
        )


percent : Float -> String
percent value =
    String.fromFloat value ++ " %"


comboData : Chart.Data
comboData =
    Chart.byCategory
        [ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" ]
        [ Chart.series "Orders" [ 1840, 1720, 2105, 2290, 2410, 2380, 1980, 2060, 2540, 2760, 3320, 3890 ] |> Chart.asBars
        , Chart.series "Conversion" [ 2.4, 2.3, 2.7, 2.9, 3.1, 3.0, 2.6, 2.8, 3.2, 3.4, 3.9, 4.3 ] |> Chart.secondaryAxis
        ]


comboExamples : Config.Config -> Locale -> List (Html Msg)
comboExamples playground locale =
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Combo chart: bars and a line on a second axis"
        , description = Just "Chart.combo draws a series as a line unless it says asBars. A series with secondaryAxis is read against its own axis on the right, described by secondaryUnit, secondaryYMin and secondaryYMax: orders and conversion share the months but not the scale. The gridlines follow the left axis."
        , code = Just """Chart.combo
    [ Chart.title "Orders and conversion"
    , Chart.categories months
    , Chart.secondaryUnit "%"
    , Chart.secondaryYMin 0
    ]
    [ Chart.series "Orders" orders |> Chart.asBars
    , Chart.series "Conversion" conversion |> Chart.secondaryAxis
    ]"""
        }
        (Chart.combo
            (common playground locale 260 "Orders and conversion, 2026"
                ++ [ Chart.categories (months locale), Chart.secondaryUnit "%", Chart.secondaryYMin 0, Chart.secondaryYMax 5 ]
            )
            [ Chart.series "Orders" [ 1840, 1720, 2105, 2290, 2410, 2380, 1980, 2060, 2540, 2760, 3320, 3890 ] |> Chart.asBars
            , Chart.series "Conversion" [ 2.4, 2.3, 2.7, 2.9, 3.1, 3.0, 2.6, 2.8, 3.2, 3.4, 3.9, 4.3 ] |> Chart.secondaryAxis
            ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Combo chart with two bar series and two lines"
        , description = Just "Bars sit side by side in each category and the left axis includes zero. Lines can be dashed or given a meaning like in a line chart; secondaryValueFormat writes the right axis."
        , code = Just """Chart.combo [ Chart.categories quarters, Chart.secondaryValueFormat percent ]
    [ Chart.series "Domestic" domestic |> Chart.asBars
    , Chart.series "Export" export |> Chart.asBars
    , Chart.series "Return rate" returns |> Chart.secondaryAxis |> Chart.withTone Danger
    , Chart.series "Target" target |> Chart.secondaryAxis |> Chart.dashed |> Chart.withSlot 8
    ]"""
        }
        (Chart.combo
            (common playground locale 260 "Shipments and returns"
                ++ [ Chart.categories [ "Q1 2025", "Q2 2025", "Q3 2025", "Q4 2025", "Q1 2026", "Q2 2026", "Q3 2026", "Q4 2026" ]
                   , Chart.secondaryValueFormat percent
                   , Chart.secondaryYMin 0
                   ]
            )
            [ Chart.series "Domestic" [ 5120, 5480, 5010, 6240, 5660, 5930, 5470, 6890 ] |> Chart.asBars
            , Chart.series "Export" [ 2310, 2480, 2690, 2940, 3120, 3380, 3510, 3980 ] |> Chart.asBars
            , Chart.series "Return rate" [ 6.1, 5.8, 6.4, 7.9, 6.2, 5.6, 5.9, 7.4 ] |> Chart.secondaryAxis |> Chart.withTone Danger
            , Chart.series "Target" (List.repeat 8 6) |> Chart.secondaryAxis |> Chart.dashed |> Chart.withSlot 8
            ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Combo chart on a time axis: daily revenue and its 7-day average"
        , description = Just "Chart.combo takes dates (and times) like line and bar. Here the shop is closed at weekends, so the days are not evenly spaced: each bar sits at its day, as wide as the smallest step between two days, the ticks are those of the time axis, and the average line is bridged by a dashed line over each weekend. The arrow keys walk the days in time order; the hidden table lists every day."
        , code = Just """Chart.combo
    [ Chart.title "Daily revenue"
    , Chart.dates (List.map .day days)
    , Chart.settings model.settings
    ]
    [ Chart.series "Revenue" (List.map .amount days) |> Chart.asBars
    , Chart.series "7-day average" (movingAverage 7 (List.map .amount days))
    ]"""
        }
        (Chart.combo
            (common playground locale 240 "Daily revenue, December 2026"
                ++ [ Chart.dates (List.map .day dailyRevenue) ]
            )
            [ Chart.series "Revenue" (List.map .amount dailyRevenue) |> Chart.asBars
            , Chart.series "7-day average" (movingAverage 7 (List.map .amount dailyRevenue))
            ]
        )
    ]


{-| The weekdays of the first four weeks of December 2026 (the 1st is a Tuesday), with
a revenue for each.
-}
dailyRevenue : List { day : Date.Date, amount : Float }
dailyRevenue =
    List.range 1 28
        |> List.filter (\d -> modBy 7 d /= 5 && modBy 7 d /= 6)
        |> List.indexedMap
            (\i d ->
                Date.fromParts 2026 12 d
                    |> Maybe.map (\day -> { day = day, amount = 3900 + toFloat (modBy 5 (i * 3)) * 380 + toFloat i * 45 })
            )
        |> List.filterMap identity


{-| The mean of each value and the `size - 1` values before it.
-}
movingAverage : Int -> List Float -> List Float
movingAverage size values =
    List.indexedMap
        (\i _ ->
            let
                window =
                    List.drop (max 0 (i - size + 1)) (List.take (i + 1) values)
            in
            List.sum window / toFloat (max 1 (List.length window))
        )
        values


warehousePoints : List Chart.Point
warehousePoints =
    let
        wp x y size name =
            Chart.point x y |> Chart.pointSize size |> Chart.pointLabel name
    in
    [ wp 4 910 120 "Oslo Central"
    , wp 11 840 96 "Drammen"
    , wp 18 705 74 "Moss"
    , wp 26 640 61 "Hamar"
    , wp 38 575 52 "Lillehammer"
    , wp 52 498 44 "Skien"
    , wp 71 410 37 "Kristiansand"
    , wp 95 365 31 "Stavanger"
    , wp 118 290 24 "Bergen"
    , wp 142 240 19 "Alesund"
    , wp 176 205 16 "Trondheim"
    , wp 230 138 11 "Bodo"
    ]


scatterSeries : List Chart.PointSeries
scatterSeries =
    let
        cloud name offset seed =
            Chart.pointSeries name
                (List.range 0 29
                    |> List.map
                        (\i ->
                            let
                                x =
                                    toFloat (modBy 97 (i * seed + offset)) + 3

                                noise =
                                    toFloat (modBy 23 (i * 7 + seed)) - 11
                            in
                            Chart.point x (toFloat (round (420 - 2.6 * x + noise * 9)))
                        )
                )
    in
    [ cloud "Road" 5 31, cloud "Rail" 40 17, cloud "Sea" 22 43 ]


scatterExamples : Config.Config -> Locale -> List (Html Msg)
scatterExamples playground locale =
    let
        axes =
            [ Chart.xAxisLabel "Distance to the customer (km)", Chart.yAxisLabel "Orders per day", Chart.xValueFormat (\km -> String.fromFloat km ++ " km") ]
    in
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Scatter chart"
        , description = Just "Chart.scatter puts every point at its x and y on two numeric axes. Points are a little transparent so that overlapping points can be told apart; every point series has its own color, its own marker shape (colour is never the only cue) and a legend entry. xAxisLabel and yAxisLabel title the axes and head the columns of the hidden data table. Tab to the chart and the arrow keys walk the points in the order given, each with its tooltip."
        , code = Just """Chart.scatter
    [ Chart.title "Orders against distance"
    , Chart.xAxisLabel "Distance (km)"
    , Chart.yAxisLabel "Orders per day"
    ]
    [ Chart.pointSeries "Road" (List.map (\\( x, y ) -> Chart.point x y) road)
    , Chart.pointSeries "Rail" (List.map (\\( x, y ) -> Chart.point x y) rail)
    ]"""
        }
        (Chart.scatter (common playground locale 280 "Orders against distance" ++ axes) scatterSeries)
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Bubbles with a size and a label"
        , description = Just "pointSize turns the scatter chart into a bubble chart: the area follows the size, from 6 to 28 pixels across, and sizeLabel says what it means. pointLabel names a point in its tooltip, its table row and its text alternative."
        , code = Just """Chart.scatter [ Chart.sizeLabel "Staff", Chart.xAxisLabel "Distance (km)", Chart.yAxisLabel "Orders per day" ]
    [ Chart.pointSeries "Warehouses"
        [ Chart.point 4 910 |> Chart.pointSize 120 |> Chart.pointLabel "Oslo Central"
        , Chart.point 118 290 |> Chart.pointSize 24 |> Chart.pointLabel "Bergen"
        ]
    ]"""
        }
        (Chart.scatter
            (common playground locale 300 "Warehouses by distance, volume and staff" ++ Chart.sizeLabel "Staff" :: axes)
            [ Chart.pointSeries "Warehouses" warehousePoints ]
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "A route through its stops"
        , description = Just "joined draws a line through the points of a series in the order given (a delivery route, a path), under the points; labelled writes each pointLabel beside its point. The arrow keys walk the stops in route order and each tooltip ends with its place (“Point 2 of 6”); the summary before the data table says the route in words (“Truck 1: 6 points in order, from Depot to Depot.”)."
        , code = Just """Chart.scatter [ Chart.xAxisLabel "East (km)", Chart.yAxisLabel "North (km)" ]
    [ Chart.pointSeries "Truck 1"
        (List.map (\\s -> Chart.point s.east s.north |> Chart.pointLabel s.name) stops)
        |> Chart.joined
        |> Chart.labelled
    ]"""
        }
        (Chart.scatter
            (common playground locale 280 "Delivery route, truck 1" ++ [ Chart.xAxisLabel "East (km)", Chart.yAxisLabel "North (km)" ])
            [ Chart.pointSeries "Truck 1"
                (List.map (\( east, north, name ) -> Chart.point east north |> Chart.pointLabel name)
                    [ ( 0, 0, "Depot" ), ( 6, 4, "Customer A" ), ( 14, 9, "Customer B" ), ( 11, 17, "Customer C" ), ( 3, 12, "Customer D" ), ( 0, 0, "Depot" ) ]
                )
                |> Chart.joined
                |> Chart.labelled
            , Chart.pointSeries "Warehouses" [ Chart.point 8 14 |> Chart.pointLabel "North warehouse" ]
                |> Chart.labelled
            ]
        )
    ]


weekdays : List String
weekdays =
    [ "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" ]


hours : List String
hours =
    List.range 0 23 |> List.map (\h -> String.padLeft 2 '0' (String.fromInt h))


loadGrid : Chart.Grid
loadGrid =
    let
        cell day hour =
            let
                h =
                    toFloat hour

                dayFactor =
                    if day < 5 then
                        1

                    else if day == 5 then
                        0.55

                    else
                        0.3

                peak =
                    62 * e (-((h - 10.5) ^ 2) / 18) + 48 * e (-((h - 15) ^ 2) / 12)

                value =
                    toFloat (round (6 + dayFactor * peak + toFloat (modBy 7 (day * 5 + hour * 3))))
            in
            if day >= 5 && hour < 5 then
                Nothing

            else
                Just (min 100 value)

        e x =
            Basics.e ^ x
    in
    Chart.grid
        { rows = weekdays
        , columns = hours
        , cells = List.map (\day -> List.map (cell day) (List.range 0 23)) (List.range 0 6)
        }


heatmapExamples : Config.Config -> Locale -> List (Html Msg)
heatmapExamples playground locale =
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Heat map: load by weekday and hour"
        , description = Just "Chart.heatmap colors every cell by its value, darker for more, in seven steps with a legend bar. A cell that is Nothing has no measurement and is drawn hatched (the weekend nights here). Hold the pointer over a cell, or Tab to the map and walk its cells row by row with the arrow keys, to read it."
        , code = Just """Chart.heatmap [ Chart.title "Dock load", Chart.valueFormat percent ]
    (Chart.grid
        { rows = [ "Mon", "Tue" ]
        , columns = hours
        , cells = [ [ Just 12, Just 35 ], [ Just 9, Nothing ] ]
        }
    )"""
        }
        (Chart.heatmap (common playground locale 280 "Dock load by weekday and hour" ++ [ Chart.valueFormat percent ]) loadGrid)
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Heat map with value labels, a fixed range and a click"
        , description = Just "valueLabels writes the value in each cell (on up to 24 columns and 60 rows), range fixes the scale so that two maps can be compared, and onSelect makes every cell a button that sends its index, counted row by row."
        , code = Just """Chart.heatmap [ Chart.valueLabels, Chart.range 0 100, Chart.onSelect Picked ] grid"""
        }
        (Chart.heatmap
            (common playground locale 240 "Pick rate by weekday and shift"
                ++ [ Chart.valueLabels, Chart.range 0 100, Chart.valueFormat percent, Chart.onSelect Picked ]
            )
            (Chart.grid
                { rows = weekdays
                , columns = [ "Early", "Morning", "Noon", "Afternoon", "Evening", "Night" ]
                , cells =
                    [ [ Just 71, Just 88, Just 92, Just 85, Just 64, Just 38 ]
                    , [ Just 69, Just 90, Just 94, Just 87, Just 66, Just 35 ]
                    , [ Just 72, Just 91, Just 89, Just 83, Just 61, Just 33 ]
                    , [ Just 70, Just 87, Just 93, Just 86, Just 63, Just 36 ]
                    , [ Just 68, Just 84, Just 90, Just 79, Just 58, Just 31 ]
                    , [ Just 41, Just 62, Just 66, Just 52, Just 29, Nothing ]
                    , [ Just 22, Just 38, Just 41, Just 30, Just 17, Nothing ]
                    ]
                }
            )
        )
    , Doc.configuredExample playground
        [ "Chart" ]
        { title = "Heat map of states: ok, warning, critical"
        , description = Just "thresholds colors each cell by a named zone instead of a scale: a cell is in the first zone whose limit its value does not exceed. The zone is never only a color: the tooltip, the arrow keys and the data table say it after the value (“web-3 · 14:10: 96 %, Critical”), the legend names the zones, and the summary before the table counts the cells in each."
        , code = Just """Chart.heatmap
    [ Chart.valueFormat percent
    , Chart.thresholds
        [ { upTo = 70, label = "OK", tone = Success }
        , { upTo = 90, label = "Warning", tone = Warning }
        , { upTo = 100, label = "Critical", tone = Danger }
        ]
    ]
    cpuGrid"""
        }
        (Chart.heatmap
            (common playground locale 200 "CPU by server, last 30 minutes"
                ++ [ Chart.valueFormat percent
                   , Chart.valueLabels
                   , Chart.thresholds
                        [ { upTo = 70, label = Locale.pick locale { en = "OK", nb = "OK" }, tone = Success }
                        , { upTo = 90, label = Locale.pick locale { en = "Warning", nb = "Advarsel" }, tone = Warning }
                        , { upTo = 100, label = Locale.pick locale { en = "Critical", nb = "Kritisk" }, tone = Danger }
                        ]
                   ]
            )
            (Chart.grid
                { rows = [ "web-1", "web-2", "web-3", "db-1" ]
                , columns = [ "13:45", "13:50", "13:55", "14:00", "14:05", "14:10" ]
                , cells =
                    [ [ Just 42, Just 45, Just 51, Just 48, Just 44, Just 40 ]
                    , [ Just 55, Just 61, Just 72, Just 76, Just 68, Just 59 ]
                    , [ Just 63, Just 71, Just 84, Just 93, Just 95, Just 96 ]
                    , [ Just 31, Just 33, Nothing, Just 38, Just 36, Just 34 ]
                    ]
                }
            )
        )
    ]


moreStateExamples : Config.Config -> Locale -> Model -> List (Html Msg)
moreStateExamples playground locale model =
    let
        row example kind data empty =
            Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 240), Config.keep playground "Layout" "gap" (Layout.gap 5) ]))
                [ kind [] Remote.Loading
                , kind
                    [ Chart.id (chartId example), Chart.onRetry (Retry example) ]
                    (Pretend.down locale (List.member example model.retrying))
                , kind [ Chart.emptyText "No orders in this period" ] (Remote.Loaded empty)
                , kind [] (Remote.refresh (Remote.Loaded data))
                ]

        small title attrs =
            common playground locale 140 title ++ attrs
    in
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Combo, scatter and heat map: loading, failed, empty and refreshing"
        , description = Just "comboRemote, scatterRemote and heatmapRemote have the states of lineRemote: a skeleton while loading, a message with “Try again” when it failed (here the backend is down on purpose), an empty state, and, for data that is being refreshed, the chart stays on the screen while the new data is on its way. Left to right: loading, failed, empty, refreshing."
        , code = Just """Chart.comboRemote [ Chart.onRetry Reload ] (Remote.map toData model.orders)

Chart.scatterRemote [ Chart.onRetry Reload ] (Remote.map toPoints model.warehouses)

Chart.heatmapRemote [ Chart.onRetry Reload ] (Remote.map toGrid model.load)

-- while the new data is on its way
( { model | orders = Remote.refresh model.orders }, fetchOrders )"""
        }
        (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 6) ]))
            [ row "combo" (\attrs data -> Chart.comboRemote (small "Combo" attrs) data) comboData (Chart.byCategory [] [])
            , row "scatter" (\attrs data -> Chart.scatterRemote (small "Scatter" attrs) data) scatterSeries []
            , row "heatmap" (\attrs data -> Chart.heatmapRemote (small "Heat map" attrs) data) loadGrid (Chart.grid { rows = [], columns = [], cells = [] })
            ]
        )
    ]



-- REFRESHING, OLD DATA, GAUGE AND METER


donutSegments : List Chart.Segment
donutSegments =
    [ Chart.segment "Shipped" 420, Chart.segment "Picking" 310, Chart.segment "Waiting" 95 ]


refreshingExamples : Config.Config -> Locale -> List (Html Msg)
refreshingExamples playground locale =
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Refreshing line, bar and donut"
        , description = Just "While new data is on its way the chart stays on the screen, dimmed and busy, instead of going back to the skeleton."
        , code = Just "-- Remote.refresh model.visits\nChart.lineRemote [ Chart.onRetry Reload ] (Remote.map toData model.visits)"
        }
        (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 240), Config.keep playground "Layout" "gap" (Layout.gap 5) ]))
            [ Chart.lineRemote (common playground locale 120 "Line, refreshing") (Pretend.refreshing oldData)
            , Chart.barRemote (common playground locale 120 "Bars, refreshing") (Pretend.refreshing oldData)
            , Chart.donutRemote (common playground locale 120 "Donut, refreshing") (Pretend.refreshing donutSegments)
            ]
        )
    ]


oldMoreExamples : Config.Config -> Locale -> Model -> List (Html Msg)
oldMoreExamples playground locale model =
    let
        retryAttrs example =
            [ Chart.id (chartId example), Chart.onRetry (Retry example) ]

        old example data =
            Pretend.old (List.member example model.retrying) data
    in
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Old data: donut, combo, scatter and heat map"
        , description = Just "The same as for the line and bar chart: when a refresh fails the chart keeps the data it had, with the time it was loaded and “Try again”, which refreshes for a moment and fails again."
        , code = Just "Chart.donutRemote [ Chart.onRetry Reload ]\n    (Remote.refreshWith previous (Err (Remote.problem Remote.network)) now)"
        }
        (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 240), Config.keep playground "Layout" "gap" (Layout.gap 5) ]))
            [ Chart.donutRemote (common playground locale 140 "Donut, old" ++ retryAttrs "old-donut") (old "old-donut" donutSegments)
            , Chart.comboRemote (common playground locale 140 "Combo, old" ++ retryAttrs "old-combo") (old "old-combo" comboData)
            , Chart.scatterRemote (common playground locale 140 "Scatter, old" ++ retryAttrs "old-scatter") (old "old-scatter" scatterSeries)
            , Chart.heatmapRemote (common playground locale 140 "Heat map, old" ++ retryAttrs "old-heatmap") (old "old-heatmap" loadGrid)
            ]
        )
    ]


gaugeStateExamples : Config.Config -> Locale -> Model -> List (Html Msg)
gaugeStateExamples playground locale model =
    let
        zones =
            [ { upTo = 70, label = Locale.pick locale { en = "Normal", nb = "Normal" }, tone = Success }
            , { upTo = 90, label = Locale.pick locale { en = "High", nb = "Høy" }, tone = Warning }
            , { upTo = 100, label = Locale.pick locale { en = "Critical", nb = "Kritisk" }, tone = Danger }
            ]

        retryAttrs example =
            [ Chart.id (chartId example), Chart.onRetry (Retry example) ]

        attrs title =
            common playground locale 120 title ++ [ Chart.thresholds zones, Chart.unit "%" ]

        -- one row of five states; every id is distinct (kind-state)
        states kind viewChart extra =
            let
                failedId =
                    kind ++ "-failed"

                oldId =
                    kind ++ "-old"
            in
            [ viewChart (attrs (kind ++ ", loading") ++ extra) Remote.Loading
            , viewChart (attrs (kind ++ ", failed") ++ extra ++ retryAttrs failedId) (Pretend.down locale (List.member failedId model.retrying))
            , viewChart (attrs (kind ++ ", data") ++ extra) (Remote.Loaded 84)
            , viewChart (attrs (kind ++ ", refreshing") ++ extra) (Pretend.refreshing 84)
            , viewChart (attrs (kind ++ ", old data") ++ extra ++ retryAttrs oldId) (Pretend.old (List.member oldId model.retrying) 84)
            ]
    in
    [ Doc.configuredExample playground
        [ "Chart" ]
        { title = "Gauge and meter from a Remote"
        , description = Just "gaugeRemote and meterRemote draw a skeleton while the value loads, the problem with “Try again” when it failed, the value, the value dimmed while it is refreshed, and the value with the time it was loaded when the last refresh failed. A single value has no empty state: an answer without a value is a failure or a loading one."
        , code = Just "Chart.gaugeRemote [ Chart.centerCaption \"of capacity\", Chart.onRetry Reload ]\n    (Remote.map .utilization model.warehouse)\n\nChart.meterRemote [ Chart.title \"Warehouse fill\", Chart.onRetry Reload ]\n    (Remote.map .fill model.warehouse)"
        }
        (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 6) ]))
            [ Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 220), Config.keep playground "Layout" "gap" (Layout.gap 5) ]))
                (states "gauge" Chart.gaugeRemote [ Chart.width 190, Chart.centerCaption "Utilization" ])
            , Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 220), Config.keep playground "Layout" "gap" (Layout.gap 5) ]))
                (states "meter" Chart.meterRemote [])
            ]
        )
    ]
