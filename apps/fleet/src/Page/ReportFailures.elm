module Page.ReportFailures exposing (Model, Msg, Step, drillPath, init, open, update, view)

{-| The failed-deliveries report (plan screen 26): the first-attempt rate as the headline,
failures by reason (bar), the failure rate by area and weekday (heat map; selecting a cell opens
the orders that failed in the area on the weekday) and a table by area or customer
whose footers equal the headline.
-}

import Api exposing (Failure)
import Api.Reports as Reports exposing (Failures)
import Context exposing (Context)
import Copy.Reports as Words
import Html exposing (Html)
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Stat as Stat
import Klar.Table as Table
import Ui
import Ui.ReportFrame as Frame


type alias Model =
    { controls : Frame.State
    , data : Remote Failures
    , table : Table.State String
    }


type Msg
    = FrameMsg Frame.Msg
    | GotData (Result Failure Failures)
    | Group String
    | Cell Int
    | Retry
    | TableMsg Table.Msg


type alias Step =
    { model : Model, cmd : Cmd Msg, go : Maybe String, expired : Maybe Failure }


init : Model
init =
    { controls = Frame.init "report-failures"
    , data = Remote.NotAsked
    , table = Table.init "report-failures-table"
    }


path : String
path =
    "/reports/failures"


apiUrl : Frame.Frame -> String
apiUrl frame =
    "/api/reports/failures?" ++ Frame.query frame


idle : Model -> Cmd Msg -> Step
idle model cmd =
    { model = model, cmd = cmd, go = Nothing, expired = Nothing }


open : Context -> String -> Model -> Step
open ctx text model =
    let
        ( controls, cmd ) =
            Frame.open ctx text "area" model.controls
    in
    idle { model | controls = controls, data = Remote.refresh model.data }
        (Cmd.batch [ Cmd.map FrameMsg cmd, Api.get (apiUrl controls.frame) Reports.failuresDecoder GotData ])


update : Msg -> Model -> Step
update msg model =
    case msg of
        FrameMsg inner ->
            let
                done =
                    Frame.update inner model.controls

                step =
                    idle { model | controls = done.state } (Cmd.map FrameMsg done.cmd)
            in
            { step | go = Maybe.map (\f -> path ++ "?" ++ Frame.query f) done.changed, expired = done.failed }

        GotData result ->
            let
                step =
                    idle { model | data = Remote.settle model.data (Result.mapError Api.failureProblem result) } Cmd.none
            in
            { step
                | expired =
                    case result of
                        Err f ->
                            Just f

                        Ok _ ->
                            Nothing
            }

        Group group ->
            let
                frame =
                    model.controls.frame
            in
            { model = model, cmd = Cmd.none, go = Just (path ++ "?" ++ Frame.query { frame | group = group }), expired = Nothing }

        Cell index ->
            { model = model, cmd = Cmd.none, go = drill model index, expired = Nothing }

        Retry ->
            idle { model | data = Remote.refresh model.data } (Api.get (apiUrl model.controls.frame) Reports.failuresDecoder GotData)

        TableMsg inner ->
            Table.update inner model.table |> (\( t, c ) -> idle { model | table = t } (Cmd.map TableMsg c))


{-| The orders with a failed attempt in the cell of the heat map.
-}
drill : Model -> Int -> Maybe String
drill model index =
    let
        frame =
            model.controls.frame
    in
    Remote.toMaybe model.data |> Maybe.andThen (\d -> drillPath frame (List.map Tuple.first d.areas) index)


{-| The address behind a cell: the grid is row by row, six weekdays (from Monday) a row. An order that
was delivered later is there too, so the status is not in it.
-}
drillPath : Frame.Frame -> List Int -> Int -> Maybe String
drillPath frame areas index =
    List.drop (index // 6) areas
        |> List.head
        |> Maybe.map
            (\area ->
                "/orders?failedOn="
                    ++ String.join "%2C" [ String.fromInt area, String.fromInt (modBy 6 index), frame.from, frame.to ]
                    ++ (if frame.depot > 0 then
                            "&depot=" ++ String.fromInt frame.depot

                        else
                            ""
                       )
            )


percent : Context -> Maybe Float -> String
percent ctx rate =
    rate |> Maybe.map (Format.percent ctx.locale 1) |> Maybe.withDefault "-"


ratio : Int -> Int -> Maybe Float
ratio good total =
    if total == 0 then
        Nothing

    else
        Just (toFloat good / toFloat total)


view : Context -> Model -> Html Msg
view ctx model =
    let
        word =
            Words.word ctx.locale

        frame =
            model.controls.frame

        tile id label value =
            Stat.view
                [ Stat.label (word label)
                , Stat.id id
                , Stat.settings ctx.settings
                , Stat.onRetry Retry
                , Stat.remote model.data (\d -> [ Stat.value (value d) ])
                ]
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (word "failuresTitle")
            , PageHeader.subtitle (word "failuresSubtitle")
            , PageHeader.actions [ Ui.exportLink ctx ("/api/reports/failures/export.csv?" ++ Frame.query frame) ]
            ]
        , Frame.view ctx FrameMsg model.controls
        , Stat.row
            [ tile "report-first" "firstAttempt" (\d -> percent ctx d.firstAttemptRate)
            , tile "report-failure-rate" "failureRate" (\d -> percent ctx d.failureRate)
            , tile "report-delivered" "delivered" (.delivered >> String.fromInt)
            , tile "report-failed" "failed" (.failed >> String.fromInt)
            ]
        , Layout.grid [ Layout.columns 2, Layout.minColumn 360, Layout.gap 4 ]
            [ Card.view [ Card.title (word "byReason"), Card.headingLevel 2 ] [ reasonsChart ctx model ]
            , Card.view [ Card.title (word "heat"), Card.headingLevel 2 ] [ heatMap ctx model ]
            ]
        , SegmentedControl.view
            [ SegmentedControl.label (word "groupBy")
            , SegmentedControl.id "report-group"
            , SegmentedControl.options (List.map (\g -> SegmentedControl.option g (word g)) [ "area", "customer" ])
            , SegmentedControl.selected frame.group
            , SegmentedControl.onChange Group
            , SegmentedControl.settings ctx.settings
            ]
        , Card.view [ Card.title (word "tableFailures"), Card.headingLevel 2, Card.flush ] [ rowsTable ctx model ]
        ]


reasonsChart : Context -> Model -> Html Msg
reasonsChart ctx model =
    let
        word =
            Words.word ctx.locale

        data d =
            Chart.byCategory (List.map (.reason >> Words.failureReason ctx.locale) d.reasons)
                [ Chart.series (word "failed") (List.map (.count >> toFloat) d.reasons) ]
    in
    Chart.barRemote
        [ Chart.ariaLabel (word "byReason")
        , Chart.id "report-reasons"
        , Chart.emptyText (word "noData")
        , Chart.onRetry Retry
        , Chart.settings ctx.settings
        ]
        (Remote.map data model.data)


heatMap : Context -> Model -> Html Msg
heatMap ctx model =
    let
        word =
            Words.word ctx.locale

        grid d =
            Chart.grid
                { rows = List.map Tuple.second d.areas
                , columns = Words.weekdays ctx.locale
                , cells =
                    List.map
                        (\( id, _ ) ->
                            List.map
                                (\day ->
                                    List.filter (\c -> c.areaId == id && c.weekday == day) d.cells
                                        |> List.head
                                        |> Maybe.andThen .rate
                                        |> Maybe.map (\r -> toFloat (round (r * 1000)) / 10)
                                )
                                (List.range 0 5)
                        )
                        d.areas
                }
    in
    Chart.heatmapRemote
        [ Chart.ariaLabel (word "heat")
        , Chart.id "report-heat"
        , Chart.unit "%"
        , Chart.valueLabels
        , Chart.onSelect Cell
        , Chart.emptyText (word "noData")
        , Chart.onRetry Retry
        , Chart.settings ctx.settings
        ]
        (Remote.map grid model.data)


rowsTable : Context -> Model -> Html Msg
rowsTable ctx model =
    let
        word =
            Words.word ctx.locale

        total f rows =
            List.sum (List.map f rows)

        number locale =
            Maybe.map (Format.decimal locale 2) >> Maybe.withDefault "-"
    in
    Table.view TableMsg
        [ Table.remote (Remote.map .rows model.data)
        , Table.rowId Ids.string .key
        , Table.rowLabel .label
        , Table.columns
            [ Table.text (Table.columnId "label") (word "group") .label [ Table.minWidth 120, Table.wrap, Table.footer (\_ -> word "total") ]
            , Table.text (Table.columnId "failureRate")
                (word "failureRate")
                (\r -> percent ctx r.failureRate)
                [ Table.width 120, Table.alignRight, Table.footer (\rows -> percent ctx (ratio (total .failed rows) (total .attempts rows))) ]
            , Table.int (Table.columnId "failed") (word "failed") .failed [ Table.alignRight, Table.footerSum ]
            , Table.int (Table.columnId "delivered") (word "delivered") .delivered [ Table.alignRight, Table.footerSum ]
            , Table.int (Table.columnId "firstOk") (word "firstOk") .firstOk [ Table.alignRight, Table.footerSum ]
            , Table.text (Table.columnId "first")
                (word "firstAttempt")
                (\r -> percent ctx (ratio r.firstOk r.attempts))
                [ Table.width 150, Table.alignRight, Table.footer (\rows -> percent ctx (ratio (total .firstOk rows) (total .attempts rows))) ]
            , Table.text (Table.columnId "perDelivered")
                (word "attemptsPerDelivered")
                (\r -> number ctx.locale r.perDelivered)
                [ Table.width 150, Table.alignRight, Table.footer (\rows -> number ctx.locale (ratio (total .attempts rows) (total .delivered rows) |> Maybe.map (\_ -> toFloat (total .attempts rows) / toFloat (total .delivered rows)))) ]
            ]
        , Table.ariaLabel (word "tableFailures")
        , Table.emptyState [ EmptyState.title (word "noData") ]
        , Table.onRetry Retry
        , Table.settings ctx.settings
        ]
        model.table
