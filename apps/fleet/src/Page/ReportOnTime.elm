module Page.ReportOnTime exposing (Model, Msg, Step, init, open, update, view)

{-| The on-time report (plan screen 25): a period, a depot and a grouping (day, week, month,
customer, driver, area). The headline tiles, the chart and the table come from one answer; the
table's footer equals the headline. Late minutes by reason stand under the table,
or beside it when both have the room for every column. Selecting a
day or a customer in the chart opens the orders list with the same filter.
-}

import Api exposing (Failure)
import Api.Reports as Reports exposing (OnTime)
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
    , data : Remote OnTime
    , table : Table.State String
    , reasons : Table.State String
    }


type Msg
    = FrameMsg Frame.Msg
    | GotData (Result Failure OnTime)
    | Group String
    | Chosen Int
    | Retry
    | TableMsg Table.Msg
    | ReasonsMsg Table.Msg


{-| What Main does after a step: an address to go to, and a failure that may end the session.
-}
type alias Step =
    { model : Model, cmd : Cmd Msg, go : Maybe String, expired : Maybe Failure }


init : Model
init =
    { controls = Frame.init "report-on-time"
    , data = Remote.NotAsked
    , table = Table.init "report-on-time-table"
    , reasons = Table.init "report-on-time-reasons"
    }


path : String
path =
    "/reports/on-time"


apiUrl : String -> Frame.Frame -> String
apiUrl tail frame =
    "/api/reports/on-time" ++ tail ++ "?" ++ Frame.query frame


idle : Model -> Cmd Msg -> Step
idle model cmd =
    { model = model, cmd = cmd, go = Nothing, expired = Nothing }


{-| The address was entered: read its query, ask the server.
-}
open : Context -> String -> Model -> Step
open ctx text model =
    let
        ( controls, cmd ) =
            Frame.open ctx text "day" model.controls
    in
    idle { model | controls = controls, data = Remote.refresh model.data }
        (Cmd.batch [ Cmd.map FrameMsg cmd, Api.get (apiUrl "" controls.frame) Reports.onTimeDecoder GotData ])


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

        Chosen index ->
            { model = model, cmd = Cmd.none, go = drill model index, expired = Nothing }

        Retry ->
            idle { model | data = Remote.refresh model.data } (Api.get (apiUrl "" model.controls.frame) Reports.onTimeDecoder GotData)

        TableMsg inner ->
            Table.update inner model.table |> (\( t, c ) -> idle { model | table = t } (Cmd.map TableMsg c))

        ReasonsMsg inner ->
            Table.update inner model.reasons |> (\( t, c ) -> idle { model | reasons = t } (Cmd.map ReasonsMsg c))


{-| The orders of a chosen day or customer, over the same period.
-}
drill : Model -> Int -> Maybe String
drill model index =
    let
        frame =
            model.controls.frame

        row =
            Remote.toMaybe model.data |> Maybe.andThen (\d -> List.drop index d.rows |> List.head)

        depot =
            if frame.depot > 0 then
                "&depot=" ++ String.fromInt frame.depot

            else
                ""
    in
    case ( frame.group, row ) of
        ( "day", Just r ) ->
            Just ("/orders?window=all&from=" ++ r.key ++ "&to=" ++ r.key ++ depot)

        ( "customer", Just r ) ->
            Just ("/orders?window=all&customer=" ++ r.key ++ "&from=" ++ frame.from ++ "&to=" ++ frame.to ++ depot)

        _ ->
            Nothing


percent : Context -> Maybe Float -> String
percent ctx rate =
    rate |> Maybe.map (Format.percent ctx.locale 1) |> Maybe.withDefault "-"


rateOf : Int -> Int -> Maybe Float
rateOf good total =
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

        tile id label value caption =
            Stat.view
                (List.filterMap identity
                    [ Just (Stat.label (word label))
                    , Just (Stat.id id)
                    , Just (Stat.settings ctx.settings)
                    , Just (Stat.onRetry Retry)
                    , Just (Stat.remote model.data (\d -> [ Stat.value (value d) ] ++ caption d))
                    ]
                )
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (word "onTimeTitle")
            , PageHeader.subtitle (word "onTimeSubtitle")
            , PageHeader.actions [ Ui.exportLink ctx ("/api/reports/on-time/export.csv?" ++ Frame.query frame) ]
            ]
        , Frame.view ctx FrameMsg model.controls
        , Stat.row
            [ tile "report-rate" "rate" (\d -> percent ctx d.rate) (\d -> [ Stat.caption (Words.targetCaption ctx.locale d.targetPercent) ])
            , tile "report-windowed" "windowed" (.windowed >> String.fromInt) (\_ -> [])
            , tile "report-late" "late" (.late >> String.fromInt) (\_ -> [])
            , tile "report-late-min" "lateMin" (.lateMin >> String.fromInt) (\_ -> [])
            ]
        , SegmentedControl.view
            [ SegmentedControl.label (word "groupBy")
            , SegmentedControl.id "report-group"
            , SegmentedControl.options (List.map (\g -> SegmentedControl.option g (word g)) [ "day", "week", "month", "customer", "driver", "area" ])
            , SegmentedControl.selected frame.group
            , SegmentedControl.onChange Group
            , SegmentedControl.settings ctx.settings
            ]
        , Card.view [ Card.title (word "trend"), Card.headingLevel 2 ] [ chart ctx model ]
        , Layout.grid [ Layout.columns 2, Layout.minColumn 900, Layout.gap 4 ]
            [ Card.view [ Card.title (word "tableOnTime"), Card.headingLevel 2, Card.flush ] [ rowsTable ctx model ]
            , Card.view [ Card.title (word "lateReasons"), Card.headingLevel 2, Card.flush ] [ reasonsTable ctx model ]
            ]
        ]


{-| A day, or the Monday of a week, comes as 2026-12-17; every other row has a name already.
-}
named : Context -> { row | label : String } -> String
named ctx row =
    Ui.dateText ctx.settings row.label


chart : Context -> Model -> Html Msg
chart ctx model =
    let
        word =
            Words.word ctx.locale

        frame =
            model.controls.frame

        data d =
            Chart.byCategory (List.map (named ctx) d.rows)
                [ Chart.seriesMaybe (word "rate") (List.map (.rate >> Maybe.map (\r -> r * 100)) d.rows) ]

        common =
            [ Chart.ariaLabel (word "trend")
            , Chart.id "report-chart"
            , Chart.unit "%"
            , Chart.yMin 0
            , Chart.yMax 100
            , Chart.emptyText (word "noData")
            , Chart.onRetry Retry
            , Chart.settings ctx.settings
            ]
                ++ (if List.member frame.group [ "day", "customer" ] then
                        [ Chart.onSelect Chosen ]

                    else
                        []
                   )
    in
    if List.member frame.group [ "day", "week", "month" ] then
        Chart.lineRemote common (Remote.map data model.data)

    else
        Chart.barRemote common (Remote.map data model.data)


rowsTable : Context -> Model -> Html Msg
rowsTable ctx model =
    let
        word =
            Words.word ctx.locale

        total f rows =
            List.sum (List.map f rows)
    in
    Table.view TableMsg
        [ Table.remote (Remote.map .rows model.data)
        , Table.rowId Ids.string .key
        , Table.rowLabel (named ctx)
        , Table.columns
            [ Table.text (Table.columnId "label") (word "group") (named ctx) [ Table.sortText .label, Table.minWidth 200, Table.wrap, Table.footer (\_ -> word "total") ]
            , Table.text (Table.columnId "rate") (word "rate") (\r -> percent ctx r.rate) [ Table.width 115, Table.alignRight, Table.footer (\rows -> percent ctx (rateOf (total .onTime rows) (total .windowed rows))) ]
            , Table.int (Table.columnId "late") (word "late") .late [ Table.alignRight, Table.footerSum ]
            , Table.int (Table.columnId "lateMin") (word "lateMin") .lateMin [ Table.alignRight, Table.footerSum ]
            , Table.int (Table.columnId "windowed") (word "windowed") .windowed [ Table.alignRight, Table.footerSum ]
            , Table.int (Table.columnId "onTime") (word "onTime") .onTime [ Table.alignRight, Table.footerSum ]
            ]
        , Table.ariaLabel (word "tableOnTime")
        , Table.emptyState [ EmptyState.title (word "noData") ]
        , Table.onRetry Retry
        , Table.settings ctx.settings
        ]
        model.table


reasonsTable : Context -> Model -> Html Msg
reasonsTable ctx model =
    let
        word =
            Words.word ctx.locale
    in
    Table.view ReasonsMsg
        [ Table.remote (Remote.map .lateReasons model.data)
        , Table.rowId Ids.string .reason
        , Table.rowLabel (.reason >> Words.lateReason ctx.locale)
        , Table.columns
            [ Table.text (Table.columnId "reason") (word "reason") (.reason >> Words.lateReason ctx.locale) [ Table.footer (\_ -> word "total") ]
            , Table.int (Table.columnId "count") (word "count") .count [ Table.alignRight, Table.footerSum ]
            , Table.int (Table.columnId "minutes") (word "minutes") .minutes [ Table.alignRight, Table.footerSum ]
            ]
        , Table.ariaLabel (word "lateReasons")
        , Table.emptyState [ EmptyState.title (word "noData") ]
        , Table.onRetry Retry
        , Table.settings ctx.settings
        ]
        model.reasons
