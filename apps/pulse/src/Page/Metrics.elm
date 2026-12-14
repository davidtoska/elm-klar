module Page.Metrics exposing (Model, Msg, chart, failure, init, update, view)

{-| Screen 3: one metric for every service (or one) over a range, as a line chart along the
time of the samples. The server picks the step for the range (about 240 points).
-}

import Api exposing (Failure, Series)
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Session exposing (Context, tr)
import Time
import Url.Builder


type alias Model =
    { metric : String
    , range : String
    , service : Select.State String
    , series : Remote (List Series)
    , ticket : Int
    }


type Msg
    = SetMetric String
    | SetRange String
    | ServiceMsg (Select.Msg String)
    | GotSeries Int (Result Failure (List Series))
    | Reload


init : ( Model, Cmd Msg )
init =
    load { metric = "latency_p95_ms", range = "24h", service = Select.init "metrics-service", series = Remote.Loading, ticket = 0 }


services : List String
services =
    [ "gateway", "checkout", "payments", "search", "catalog", "auth", "notifications", "reports" ]


metrics : List ( String, String, String )
metrics =
    [ ( "latency_p95_ms", "Latency p95", "Forsinkelse p95" )
    , ( "error_rate_percent", "Error rate", "Feilrate" )
    , ( "requests_per_sec", "Requests", "Forespørsler" )
    , ( "cpu_percent", "CPU", "CPU" )
    , ( "memory_percent", "Memory", "Minne" )
    ]


load : Model -> ( Model, Cmd Msg )
load model =
    let
        ticket =
            model.ticket + 1

        params =
            [ Url.Builder.string "metric" model.metric, Url.Builder.string "range" model.range ]
                ++ (case Select.value model.service of
                        Just service ->
                            [ Url.Builder.string "service" service ]

                        Nothing ->
                            []
                   )
    in
    ( { model | ticket = ticket, series = Remote.refresh model.series }
    , Api.get ("/metrics/series" ++ Url.Builder.toQuery params) Api.seriesListDecoder (GotSeries ticket)
    )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotSeries _ (Err f) ->
            Just f

        _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        SetMetric metric ->
            load { model | metric = metric }

        SetRange range ->
            load { model | range = range }

        ServiceMsg inner ->
            let
                ( service, cmd ) =
                    Select.update inner model.service

                ( next, fetch ) =
                    if Select.value service /= Select.value model.service then
                        load { model | service = service }

                    else
                        ( { model | service = service }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map ServiceMsg cmd, fetch ] )

        GotSeries ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none )

            else
                ( { model | series = Remote.settle model.series (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            load model


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            tr ctx.settings

        metricName =
            metrics
                |> List.filter (\( key, _, _ ) -> key == model.metric)
                |> List.head
                |> Maybe.map (\( _, en, nb ) -> t en nb)
                |> Maybe.withDefault model.metric

        unit =
            Remote.toMaybe model.series |> Maybe.andThen List.head |> Maybe.map .unit |> Maybe.withDefault ""
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t "Metrics" "Målinger")
            , PageHeader.subtitle (t "Samples every 5 minutes, kept for 7 days" "Måling hvert 5. minutt, lagret i 7 dager")
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings ctx.settings ] (t "Refresh" "Oppdater") ]
            ]
        , Layout.row [ Layout.gap 4, Layout.wrap ]
            [ SegmentedControl.view
                [ SegmentedControl.id "metrics-metric"
                , SegmentedControl.label (t "Metric" "Måling")
                , SegmentedControl.options (List.map (\( key, en, nb ) -> SegmentedControl.option key (t en nb)) metrics)
                , SegmentedControl.selected model.metric
                , SegmentedControl.onChange SetMetric
                ]
            , SegmentedControl.view
                [ SegmentedControl.id "metrics-range"
                , SegmentedControl.label (t "Range" "Periode")
                , SegmentedControl.options (List.map (\r -> SegmentedControl.option r r) [ "1h", "6h", "24h", "7d" ])
                , SegmentedControl.selected model.range
                , SegmentedControl.onChange SetRange
                ]
            , Select.view ServiceMsg
                [ Select.label (t "Service" "Tjeneste")
                , Select.placeholder (t "All services" "Alle tjenester")
                , Select.clearable
                , Select.options (List.map (\s -> Select.option s s) services)
                , Select.settings ctx.settings
                ]
                model.service
            ]
        , Card.view [ Card.title metricName, Card.headingLevel 2 ]
            [ chart ctx { title = metricName, unit = unit, id = "metrics-chart", onRetry = Reload } model.series ]
        ]


{-| A line per service along the time of the samples (UTC). Klar.Chart has no time axis, so
the times are categories: hours and minutes within a day, day and hour beyond.
-}
chart : Context -> { title : String, unit : String, id : String, onRetry : msg } -> Remote (List Series) -> Html msg
chart ctx options remote =
    let
        data list =
            let
                times =
                    List.head list |> Maybe.map (.points >> List.map .t) |> Maybe.withDefault []

                long =
                    case ( List.head times, List.head (List.reverse times) ) of
                        ( Just first, Just last ) ->
                            last - first > 2 * 86400

                        _ ->
                            False
            in
            Chart.byCategory (List.map (timeLabel long) times)
                (List.map (\s -> Chart.series s.service (List.map .v s.points)) list)
    in
    Chart.lineRemote
        [ Chart.id options.id
        , Chart.title options.title
        , Chart.ariaLabel options.title
        , Chart.unit options.unit
        , Chart.maxLabels 8
        , Chart.pointsOnHover
        , Chart.legend
        , Chart.includeZero
        , Chart.onRetry options.onRetry
        , Chart.emptyText (tr ctx.settings "No samples in this range." "Ingen målinger i denne perioden.")
        , Chart.settings ctx.settings
        ]
        (Remote.map data remote)


timeLabel : Bool -> Int -> String
timeLabel long seconds =
    let
        posix =
            Time.millisToPosix (seconds * 1000)

        two n =
            String.padLeft 2 '0' (String.fromInt n)

        clock =
            two (Time.toHour Time.utc posix) ++ ":" ++ two (Time.toMinute Time.utc posix)
    in
    if long then
        two (Time.toDay Time.utc posix) ++ ". " ++ clock

    else
        clock
