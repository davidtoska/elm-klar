module Page.ReportUtilisation exposing (Model, Msg, Step, init, open, update, view)

{-| The utilisation and cost report (plan screen 30, D5): a period, a depot and a grouping (vehicle
kind, vehicle, driver, depot). The headline, the chart and the table come from one answer; the
table's footer is worked out in the same way as the headline and is equal to it. Amounts are `Money`
all the way; only the chart draws them as numbers.
-}

import Api exposing (Failure)
import Api.Utilisation as Utilisation exposing (Report, Row)
import Context exposing (Context)
import Copy
import Copy.Reports as Words
import Html exposing (Html)
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Stat as Stat
import Klar.Table as Table
import Ui
import Ui.ReportFrame as Frame


type alias Model =
    { controls : Frame.State
    , data : Remote Report
    , table : Table.State String
    }


type Msg
    = FrameMsg Frame.Msg
    | GotData (Result Failure Report)
    | Group String
    | Retry
    | TableMsg Table.Msg


{-| What Main does after a step: an address to go to, and a failure that may end the session.
-}
type alias Step =
    { model : Model, cmd : Cmd Msg, go : Maybe String, expired : Maybe Failure }


init : Model
init =
    { controls = Frame.init "report-utilisation"
    , data = Remote.NotAsked
    , table = Table.init "report-utilisation-table"
    }


address : Frame.Frame -> String
address frame =
    "/reports/utilisation?" ++ Frame.query frame


load : Frame.Frame -> Cmd Msg
load frame =
    Api.get ("/api/reports/utilisation?" ++ Frame.query frame) Utilisation.decoder GotData


idle : Model -> Cmd Msg -> Step
idle model cmd =
    { model = model, cmd = cmd, go = Nothing, expired = Nothing }


{-| The address was entered: read its query, ask the server. Rows of another grouping do not stay
under the new columns.
-}
open : Context -> String -> Model -> Step
open ctx text model =
    let
        ( controls, cmd ) =
            Frame.open ctx text "kind" model.controls
    in
    idle
        { model
            | controls = controls
            , data =
                if controls.frame.group == model.controls.frame.group then
                    Remote.refresh model.data

                else
                    Remote.Loading
        }
        (Cmd.batch [ Cmd.map FrameMsg cmd, load controls.frame ])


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
            { step | go = Maybe.map address done.changed, expired = done.failed }

        GotData result ->
            let
                step =
                    idle { model | data = Remote.settle model.data (Result.mapError Api.failureProblem result) } Cmd.none
            in
            case result of
                Err f ->
                    { step | expired = Just f }

                Ok _ ->
                    step

        Group group ->
            let
                frame =
                    model.controls.frame

                step =
                    idle model Cmd.none
            in
            { step | go = Just (address { frame | group = group }) }

        Retry ->
            idle { model | data = Remote.refresh model.data } (load model.controls.frame)

        TableMsg inner ->
            Table.update inner model.table |> (\( t, c ) -> idle { model | table = t } (Cmd.map TableMsg c))



-- VIEW


percent : Context -> Maybe Float -> String
percent ctx =
    Maybe.map (Format.percent ctx.locale 1) >> Maybe.withDefault "–"


decimal : Context -> Maybe Float -> String
decimal ctx =
    Maybe.map (Format.decimal ctx.locale 1) >> Maybe.withDefault "–"


labelOf : Context -> String -> Row -> String
labelOf ctx group row =
    if group == "kind" then
        Copy.status ctx.locale row.label

    else if row.label == "" then
        Words.word ctx.locale "nobody"

    else
        row.label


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
                , Stat.remote model.data (.summary >> value)
                ]
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (word "utilisationTitle")
            , PageHeader.subtitle (word "utilisationSubtitle")
            , PageHeader.actions [ Ui.exportLink ctx ("/api/reports/utilisation/export.csv?" ++ Frame.query frame) ]
            ]
        , Frame.view ctx FrameMsg model.controls
        , Stat.row
            [ tile "report-cost" "cost" (\s -> [ Stat.money s.cost ])
            , tile "report-per-stop" "costPerStop" (.perStop >> Maybe.map (Stat.money >> List.singleton) >> Maybe.withDefault [ Stat.value "–" ])
            , tile "report-load" "loadFactor" (\s -> [ Stat.value (percent ctx (Utilisation.load [ s ])) ])
            , tile "report-stops-hour" "stopsPerHour" (\s -> [ Stat.value (decimal ctx (Utilisation.stopsPerHour [ s ])), Stat.caption (word "kmPerStop" ++ ": " ++ decimal ctx (Utilisation.kmPerStop [ s ])) ])
            ]
        , SegmentedControl.view
            [ SegmentedControl.label (word "groupBy")
            , SegmentedControl.id "report-group"
            , SegmentedControl.options (List.map (\( g, name ) -> SegmentedControl.option g (word name)) [ ( "kind", "vehicleKind" ), ( "vehicle", "vehicle" ), ( "driver", "driver" ), ( "depot", "depot" ) ])
            , SegmentedControl.selected frame.group
            , SegmentedControl.onChange Group
            , SegmentedControl.settings ctx.settings
            ]
        , Card.view [ Card.title (word "costChart"), Card.headingLevel 2 ] [ chart ctx frame.group model.data ]
        , Card.view [ Card.title (word "utilisationTable"), Card.headingLevel 2, Card.flush ] [ rowsTable ctx frame.group model ]
        ]


{-| The cost of a stop in the twenty groups where it is highest.
-}
chart : Context -> String -> Remote Report -> Html Msg
chart ctx group data =
    let
        amount =
            .perStop >> Maybe.map Money.toFloat

        shown report =
            List.filter (\r -> r.perStop /= Nothing) report.rows
                |> List.sortBy (amount >> Maybe.withDefault 0 >> negate)
                |> List.take 20
    in
    Chart.barRemote
        [ Chart.ariaLabel (Words.word ctx.locale "costChart")
        , Chart.id "report-chart"
        , Chart.unit "NOK"
        , Chart.yMin 0
        , Chart.emptyText (Words.word ctx.locale "noData")
        , Chart.onRetry Retry
        , Chart.settings ctx.settings
        ]
        (Remote.map
            (\report ->
                Chart.byCategory (List.map (labelOf ctx group) (shown report))
                    [ Chart.seriesMaybe (Words.word ctx.locale "costPerStop") (List.map amount (shown report)) ]
            )
            data
        )


rowsTable : Context -> String -> Model -> Html Msg
rowsTable ctx group model =
    let
        word =
            Words.word ctx.locale

        share name calculate width =
            Table.text (Table.columnId name)
                (word name)
                (\r -> percent ctx (calculate [ r ]))
                [ Table.alignRight, Table.width width, Table.sortNumber (\r -> calculate [ r ] |> Maybe.withDefault -1), Table.footer (calculate >> percent ctx) ]

        number name calculate width =
            Table.text (Table.columnId name)
                (word name)
                (\r -> decimal ctx (calculate [ r ]))
                [ Table.alignRight, Table.width width, Table.sortNumber (\r -> calculate [ r ] |> Maybe.withDefault -1), Table.footer (calculate >> decimal ctx) ]

        perStop =
            Maybe.map (Money.toString ctx.locale) >> Maybe.withDefault "–"
    in
    Table.view TableMsg
        [ Table.remote (Remote.map .rows model.data)
        , Table.rowId Ids.string .key
        , Table.rowLabel (labelOf ctx group)
        , Table.columns
            (List.concat
                [ [ Table.text (Table.columnId "label") (word (groupWord group)) (labelOf ctx group) [ Table.minWidth 120, Table.wrap, Table.pinned, Table.footer (\_ -> word "total") ]
                  , Table.int (Table.columnId "routes") (word "routes") .routes [ Table.alignRight, Table.footerSum ]
                  , Table.int (Table.columnId "stops") (word "stops") .stops [ Table.alignRight, Table.footerSum ]
                  ]
                , [ Table.money (Table.columnId "cost") (word "cost") .cost [ Table.footerSum ]
                  , Table.text (Table.columnId "costPerStop")
                        (word "costPerStop")
                        (.perStop >> perStop)
                        [ Table.alignRight
                        , Table.width 130
                        , Table.sortNumber (.perStop >> Maybe.map Money.toMinor >> Maybe.withDefault -1 >> toFloat)
                        , Table.footer (\_ -> Remote.toMaybe model.data |> Maybe.andThen (.summary >> .perStop) |> perStop)
                        ]
                  ]
                , [ share "loadFactor" Utilisation.load 110
                  , number "stopsHour" Utilisation.stopsPerHour 110
                  , number "kmPerStop" Utilisation.kmPerStop 100
                  ]
                , if group == "driver" then
                    []

                  else
                    [ share "daysUsed" Utilisation.usedDays 110 ]
                , if group == "driver" || group == "depot" then
                    [ share "workShare" Utilisation.workShare 110 ]

                  else
                    []
                ]
            )
        , Table.ariaLabel (word "utilisationTable")
        , Table.emptyState [ EmptyState.title (word "noData") ]
        , Table.onRetry Retry
        , Table.settings ctx.settings
        ]
        model.table


groupWord : String -> String
groupWord group =
    if group == "kind" then
        "vehicleKind"

    else
        group
