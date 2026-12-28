module Page.Reports.Sla exposing (Msg, State, init, open, update, view)

{-| Report: SLA compliance (screen 23). One answer feeds the numbers, the chart, the table and
the list of breaches. A bar, a table row, a number and a breach all open the ticket list with
the period and the parameters the server sent, so the number and the list agree.
-}

import Api
import Api.Reports as Report
import Context exposing (Context, Out(..))
import Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Dashboard exposing (ticketsRoute)
import Route


type Dimension
    = ByQueue
    | ByPriority


type alias State =
    { report : Remote Report.Sla
    , address : String
    , tabs : Tabs.State Dimension
    , table : Table.State Int
    }


type Msg
    = Got (Result Remote.Problem Report.Sla)
    | TabsMsg (Tabs.Msg Dimension)
    | TableMsg Table.Msg
    | OpenList String
    | OpenTicket Int
    | Pick Dimension Int
    | Retry


init : State
init =
    { report = Remote.NotAsked
    , address = ""
    , tabs = Tabs.init "sla-dimension" ByQueue
    , table = Table.init "sla-table"
    }


open : Context -> String -> State -> ( State, Cmd Msg )
open context address state =
    ( { state | report = Remote.refresh state.report, address = address }
    , Api.get (Context.locale context) ("/api/reports/sla?" ++ address) Report.sla Got
    )


rowsOf : Dimension -> Report.Sla -> List Report.SlaRow
rowsOf dimension report =
    case dimension of
        ByQueue ->
            report.byQueue

        ByPriority ->
            report.byPriority


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        go route =
            ( state, Cmd.none, Just (Go route) )
    in
    case msg of
        Got (Ok report) ->
            ( { state | report = Remote.settle state.report (Ok report) }, Cmd.none, Nothing )

        Got (Err failure) ->
            ( { state | report = Remote.settle state.report (Err failure) }
            , Cmd.none
            , if KlarApi.sessionEnded failure then
                Just SessionEnded

              else
                Nothing
            )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner state.tabs
            in
            ( { state | tabs = tabs }, Cmd.map TabsMsg cmd, Nothing )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state | table = table }, Cmd.map TableMsg cmd, Nothing )

        OpenList params ->
            go (ticketsRoute params)

        OpenTicket id ->
            go (Route.Ticket id)

        Pick dimension index ->
            Remote.toMaybe state.report
                |> Maybe.andThen (rowsOf dimension >> List.drop index >> List.head)
                |> Maybe.map (\row -> go (ticketsRoute row.query))
                |> Maybe.withDefault ( state, Cmd.none, Nothing )

        Retry ->
            open context state.address state |> (\( next, cmd ) -> ( next, cmd, Nothing ))


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4, Layout.id "report-sla" ]
        [ Layout.grid [ Layout.columns 3, Layout.minColumn 220, Layout.gap 4 ]
            [ stat settings state "stat-sla-total" (Copy.p l "Overholdt SLA" "SLA met") .total
            , clockStat settings state "stat-sla-first" (Copy.p l "Første svar i tide" "First response on time") .firstResponse
            , clockStat settings state "stat-sla-resolution" (Copy.p l "Løsning i tide" "Resolved in time") .resolution
            ]
        , Tabs.view TabsMsg
            [ Tabs.ariaLabel (Copy.p l "Fordeling" "Breakdown")
            , Tabs.settings settings
            , Tabs.tabs
                [ Tabs.tab ByQueue (Copy.p l "Per kø" "By queue") |> Tabs.withPanel (\() -> panel settings state ByQueue)
                , Tabs.tab ByPriority (Copy.p l "Per prioritet" "By priority") |> Tabs.withPanel (\() -> panel settings state ByPriority)
                ]
            ]
            state.tabs
        , Layout.stack [ Layout.gap 2, Layout.id "sla-breaches" ]
            [ Text.headingAt 2 (Copy.p l "Brudd" "Breaches")
            , breaches settings state
            ]
        ]


stat : Settings -> State -> String -> String -> (Report.Sla -> Report.SlaRow) -> Html Msg
stat settings state id label read =
    Stat.view
        [ Stat.id id
        , Stat.label label
        , Stat.settings settings
        , Stat.onRetry Retry
        , Stat.remote state.report
            (\report ->
                let
                    row =
                        read report
                in
                share row.percent row.met row.total ++ [ Stat.onClick (OpenList row.query) ]
            )
        ]


{-| A share with its two numbers. Of nothing there is no share: a dash, not 0 %.
-}
share : Float -> Int -> Int -> List (Stat.Attribute Msg)
share percent part whole =
    if whole == 0 then
        [ Stat.value "–", Stat.caption "0 / 0" ]

    else
        [ Stat.decimal 1 percent, Stat.unit "%", Stat.caption (String.fromInt part ++ " / " ++ String.fromInt whole) ]


clockStat : Settings -> State -> String -> String -> (Report.Sla -> Report.Clock) -> Html Msg
clockStat settings state id label clock =
    Stat.view
        [ Stat.id id
        , Stat.label label
        , Stat.settings settings
        , Stat.onRetry Retry
        , Stat.remote state.report
            (\report ->
                let
                    c =
                        clock report
                in
                share c.percent c.hit (c.hit + c.miss)
            )
        ]


rowName : Settings -> Dimension -> Report.SlaRow -> String
rowName settings dimension row =
    case dimension of
        ByQueue ->
            row.name

        ByPriority ->
            Copy.priorityName (Settings.locale settings) row.key


panel : Settings -> State -> Dimension -> Html Msg
panel settings state dimension =
    let
        l =
            Settings.locale settings

        rows =
            Remote.map (rowsOf dimension) state.report
    in
    Layout.stack [ Layout.gap 4 ]
        [ Chart.barRemote
            [ Chart.id "chart-sla-report"
            , Chart.ariaLabel (Copy.p l "SLA-utfall per kø eller prioritet" "SLA outcome by queue or priority")
            , Chart.settings settings
            , Chart.onRetry Retry
            , Chart.stacked
            , Chart.legend
            , Chart.emptyText (Copy.p l "Ingen saker i perioden." "No tickets in the period.")
            , Chart.onSelect (Pick dimension)
            ]
            (Remote.map
                (\rs ->
                    Chart.byCategory (List.map (rowName settings dimension) rs)
                        [ Chart.series (Copy.p l "Overholdt" "Met") (List.map (.met >> toFloat) rs) |> Chart.withTone Theme.Success
                        , Chart.series (Copy.p l "Brutt" "Missed") (List.map (.missed >> toFloat) rs) |> Chart.withTone Theme.Warning
                        , Chart.series (Copy.p l "Brutt nå" "Breached now") (List.map (.breached >> toFloat) rs) |> Chart.withTone Theme.Danger
                        ]
                )
                rows
            )
        , Table.view TableMsg
            [ Table.columns (columns settings dimension)
            , Table.rowId Ids.int .id
            , Table.rowLabel (rowName settings dimension)
            , Table.remote rows
            , Table.onRetry Retry
            , Table.onRowClick (\row -> OpenList row.query)
            , Table.exportCsv "sla-report.csv"
            , Table.ariaLabel (Copy.p l "SLA-utfall" "SLA outcome")
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Copy.p l "Ingen saker i perioden" "No tickets in the period"), EmptyState.settings settings ]
            ]
            state.table
        ]


columns : Settings -> Dimension -> List (Table.Column Report.SlaRow Msg)
columns settings dimension =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.text (id "name")
        (case dimension of
            ByQueue ->
                Copy.p l "Kø" "Queue"

            ByPriority ->
                Copy.p l "Prioritet" "Priority"
        )
        (rowName settings dimension)
        [ Table.minWidth 160 ]
    , Table.int (id "met") (Copy.p l "Overholdt" "Met") .met []
    , Table.int (id "missed") (Copy.p l "Brutt" "Missed") .missed []
    , Table.int (id "breached") (Copy.p l "Brutt nå" "Breached now") .breached []
    , Table.int (id "total") (Copy.p l "Totalt" "Total") .total []
    , Table.float (id "percent") (Copy.p l "Overholdt %" "Met %") 1 .percent []
    ]


breaches : Settings -> State -> Html Msg
breaches settings state =
    let
        l =
            Settings.locale settings

        row item =
            ( String.fromInt item.id
            , ListItem.view
                [ ListItem.id ("breach-" ++ String.fromInt item.id)
                , ListItem.secondary (item.queue ++ " · " ++ Copy.priorityName l item.priority ++ " · " ++ kind l item.kind)
                , ListItem.accent
                    (if item.kind == "breached" then
                        Theme.Danger

                     else
                        Theme.Warning
                    )
                , ListItem.onClick (OpenTicket item.id)
                ]
                ("#" ++ String.fromInt item.id ++ " " ++ item.subject)
            )

        kind lang k =
            if k == "breached" then
                Copy.p lang "Brutt nå" "Breached now"

            else
                Copy.p lang "Brutt" "Missed"
    in
    ListItem.viewRemote
        [ ListItem.listId "list-breaches"
        , ListItem.ariaLabel (Copy.p l "Saker med brutt SLA" "Tickets with a broken SLA")
        , ListItem.settings settings
        , ListItem.onRetry Retry
        , ListItem.emptyState [ EmptyState.title (Copy.p l "Ingen brudd i perioden." "No breaches in the period."), EmptyState.compact ]
        ]
        (Remote.map (.breaches >> List.map row) state.report)
