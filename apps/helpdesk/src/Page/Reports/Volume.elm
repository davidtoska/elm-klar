module Page.Reports.Volume exposing (Msg, State, init, open, update, view)

{-| Report: volume and contact reasons (screen 24). Created, solved and backlog per day (per
month above 120 days), tickets by channel, a heat map of weekday by hour, and the top contact
reasons with the change against the period just before. Bars and rows open the ticket list
with the period and the parameters the server sent.
-}

import Api
import Api.Reports as Report
import Context exposing (Context, Out(..))
import Copy
import Copy.NewTicket
import Html exposing (Html)
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Page.Dashboard exposing (ticketsRoute)


type alias State =
    { report : Remote Report.Volume
    , address : String
    , channels : Table.State Int
    , reasons : Table.State Int
    , gaps : Table.State Int
    }


type Msg
    = Got (Result Api.Failure Report.Volume)
    | ChannelsMsg Table.Msg
    | ReasonsMsg Table.Msg
    | GapsMsg Table.Msg
    | OpenList String
    | PickReason Int
    | Retry


init : State
init =
    { report = Remote.NotAsked
    , address = ""
    , channels = Table.init "volume-channels"
    , reasons = Table.init "volume-reasons"
    , gaps = Table.init "volume-gaps"
    }


open : Context -> String -> State -> ( State, Cmd Msg )
open context address state =
    ( { state | report = Remote.refresh state.report, address = address }
    , Api.get (Context.locale context) ("/api/reports/volume?" ++ address) Report.volume Got
    )


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    case msg of
        Got (Ok report) ->
            ( { state | report = Remote.settle state.report (Ok report) }, Cmd.none, Nothing )

        Got (Err failure) ->
            ( { state | report = Remote.settle state.report (Err failure.problem) }
            , Cmd.none
            , if Api.expired failure then
                Just SessionEnded

              else
                Nothing
            )

        ChannelsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.channels
            in
            ( { state | channels = table }, Cmd.map ChannelsMsg cmd, Nothing )

        ReasonsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.reasons
            in
            ( { state | reasons = table }, Cmd.map ReasonsMsg cmd, Nothing )

        GapsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.gaps
            in
            ( { state | gaps = table }, Cmd.map GapsMsg cmd, Nothing )

        OpenList params ->
            ( state, Cmd.none, Just (Go (ticketsRoute params)) )

        PickReason index ->
            Remote.toMaybe state.report
                |> Maybe.andThen (.reasons >> List.drop index >> List.head)
                |> Maybe.map (\reason -> ( state, Cmd.none, Just (Go (ticketsRoute reason.query)) ))
                |> Maybe.withDefault ( state, Cmd.none, Nothing )

        Retry ->
            open context state.address state |> (\( next, cmd ) -> ( next, cmd, Nothing ))


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings

        count id label read =
            Stat.view
                [ Stat.id id
                , Stat.label label
                , Stat.settings settings
                , Stat.onRetry Retry
                , Stat.remote state.report (\r -> [ Stat.int (read r) ])
                ]
    in
    Layout.stack [ Layout.gap 4, Layout.id "report-volume" ]
        [ Layout.grid [ Layout.columns 3, Layout.minColumn 220, Layout.gap 4 ]
            [ count "stat-created" (Copy.p l "Opprettet" "Created") .created
            , count "stat-solved" (Copy.p l "Løst" "Solved") .solved
            , count "stat-backlog" (Copy.p l "Restanse ved slutten" "Backlog at the end") .backlog
            ]
        , flowChart settings state
        , Layout.stack [ Layout.gap 2, Layout.id "volume-reasons-section" ]
            [ Text.headingAt 2 (Copy.p l "Vanligste kontaktårsaker" "Top contact reasons")
            , reasonChart settings state
            , reasonTable settings state
            ]
        , Layout.stack [ Layout.gap 2, Layout.id "volume-gaps-section" ]
            [ Text.headingAt 2 (Copy.p l "Årsaker uten lenket artikkel" "Reasons with no linked article")
            , Text.paragraph (Copy.p l "Kontaktårsaker med saker i perioden der ingen svar lenket til en artikkel. Uten en publisert artikkel mangler den; med en blir den ikke brukt." "Contact reasons with tickets in the period where no reply linked an article. With no published article one is missing; with one, it is not used.")
            , gapTable settings state
            ]
        , Layout.grid [ Layout.columns 2, Layout.minColumn 280, Layout.gap 4 ]
            [ Layout.stack [ Layout.gap 2, Layout.id "volume-channels-section" ]
                [ Text.headingAt 2 (Copy.p l "Per kanal" "By channel")
                , channelTable settings state
                ]
            , Layout.stack [ Layout.gap 2, Layout.id "volume-heat-section" ]
                [ Text.headingAt 2 (Copy.p l "Når sakene kommer inn" "When tickets arrive")
                , heatmap settings state
                ]
            ]
        ]


flowChart : Settings -> State -> Html Msg
flowChart settings state =
    let
        l =
            Settings.locale settings

        label granularity key =
            if granularity == "month" then
                key

            else
                String.dropLeft 5 key
    in
    Chart.comboRemote
        [ Chart.id "chart-volume"
        , Chart.ariaLabel (Copy.p l "Opprettet, løst og restanse" "Created, solved and backlog")
        , Chart.settings settings
        , Chart.onRetry Retry
        , Chart.legend
        ]
        (Remote.map
            (\r ->
                Chart.byCategory (List.map (.key >> label r.granularity) r.buckets)
                    [ Chart.series (Copy.p l "Opprettet" "Created") (List.map (.created >> toFloat) r.buckets) |> Chart.asBars
                    , Chart.series (Copy.p l "Løst" "Solved") (List.map (.solved >> toFloat) r.buckets) |> Chart.asBars
                    , Chart.series (Copy.p l "Restanse" "Backlog") (List.map (.backlog >> toFloat) r.buckets) |> Chart.secondaryAxis
                    ]
            )
            state.report
        )


reasonName : Settings -> Report.Reason -> String
reasonName settings reason =
    Copy.p (Settings.locale settings) reason.nameNb reason.name


reasonChart : Settings -> State -> Html Msg
reasonChart settings state =
    let
        l =
            Settings.locale settings
    in
    Chart.barRemote
        [ Chart.id "chart-reasons"
        , Chart.ariaLabel (Copy.p l "Vanligste kontaktårsaker" "Top contact reasons")
        , Chart.settings settings
        , Chart.onRetry Retry
        , Chart.horizontal
        , Chart.valueLabels
        , Chart.emptyText (Copy.p l "Ingen saker med årsak i perioden." "No tickets with a reason in the period.")
        , Chart.onSelect PickReason
        ]
        (Remote.map
            (\r ->
                Chart.byCategory (List.map (reasonName settings) r.reasons)
                    [ Chart.series (Copy.p l "Saker" "Tickets") (List.map (.count >> toFloat) r.reasons) ]
            )
            state.report
        )


reasonTable : Settings -> State -> Html Msg
reasonTable settings state =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    Table.view ReasonsMsg
        [ Table.columns
            [ Table.text (id "reason") (Copy.p l "Årsak" "Reason") (reasonName settings) [ Table.minWidth 200 ]
            , Table.int (id "count") (Copy.p l "Saker" "Tickets") .count []
            , Table.int (id "previous") (Copy.p l "Forrige periode" "Previous period") .previous []
            , Table.int (id "change") (Copy.p l "Endring" "Change") .change []
            ]
        , Table.rowId Ids.int .id
        , Table.rowLabel (reasonName settings)
        , Table.remote (Remote.map .reasons state.report)
        , Table.onRetry Retry
        , Table.onRowClick (\row -> OpenList row.query)
        , Table.exportCsv "contact-reasons.csv"
        , Table.ariaLabel (Copy.p l "Kontaktårsaker" "Contact reasons")
        , Table.settings settings
        , Table.emptyState [ EmptyState.title (Copy.p l "Ingen årsaker i perioden" "No reasons in the period"), EmptyState.settings settings ]
        ]
        state.reasons


gapTable : Settings -> State -> Html Msg
gapTable settings state =
    let
        l =
            Settings.locale settings

        name gap =
            Copy.p l gap.nameNb gap.name
    in
    Table.view GapsMsg
        [ Table.columns
            [ Table.text (Table.columnId "reason") (Copy.p l "Årsak" "Reason") name [ Table.minWidth 200 ]
            , Table.int (Table.columnId "count") (Copy.p l "Saker" "Tickets") .count []
            , Table.int (Table.columnId "articles") (Copy.p l "Publiserte artikler" "Published articles") .articles []
            ]
        , Table.rowId Ids.int .id
        , Table.rowLabel name
        , Table.remote (Remote.map .gaps state.report)
        , Table.onRetry Retry
        , Table.onRowClick (\row -> OpenList row.query)
        , Table.exportCsv "reasons-without-article.csv"
        , Table.ariaLabel (Copy.p l "Årsaker uten lenket artikkel" "Reasons with no linked article")
        , Table.settings settings
        , Table.emptyState [ EmptyState.title (Copy.p l "Alle årsaker har en lenket artikkel" "Every reason has a linked article"), EmptyState.settings settings ]
        ]
        state.gaps


channelTable : Settings -> State -> Html Msg
channelTable settings state =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    Table.view ChannelsMsg
        [ Table.columns
            [ Table.text (id "channel") (Copy.p l "Kanal" "Channel") (.channel >> Copy.NewTicket.channelName l) [ Table.minWidth 120 ]
            , Table.int (id "count") (Copy.p l "Saker" "Tickets") .count []
            ]
        , Table.rowId Ids.int .id
        , Table.rowLabel (.channel >> Copy.NewTicket.channelName l)
        , Table.remote (Remote.map .channels state.report)
        , Table.onRetry Retry
        , Table.onRowClick (\row -> OpenList row.query)
        , Table.exportCsv "channels.csv"
        , Table.ariaLabel (Copy.p l "Saker per kanal" "Tickets by channel")
        , Table.settings settings
        , Table.emptyState [ EmptyState.title (Copy.p l "Ingen saker i perioden" "No tickets in the period"), EmptyState.settings settings ]
        ]
        state.channels


heatmap : Settings -> State -> Html Msg
heatmap settings state =
    let
        l =
            Settings.locale settings

        days =
            [ Copy.p l "Man" "Mon", Copy.p l "Tir" "Tue", Copy.p l "Ons" "Wed", Copy.p l "Tor" "Thu", Copy.p l "Fre" "Fri", Copy.p l "Lør" "Sat", Copy.p l "Søn" "Sun" ]

        hours =
            List.range 0 23 |> List.map (\h -> String.padLeft 2 '0' (String.fromInt h))
    in
    Chart.heatmapRemote
        [ Chart.id "chart-heat"
        , Chart.ariaLabel (Copy.p l "Saker etter ukedag og time" "Tickets by weekday and hour")
        , Chart.settings settings
        , Chart.onRetry Retry
        , Chart.emptyText (Copy.p l "Ingen saker i perioden." "No tickets in the period.")
        ]
        (Remote.map
            (\r ->
                Chart.grid
                    { rows = days
                    , columns = hours
                    , cells = List.map (List.map (\n -> Just (toFloat n))) r.heat
                    }
            )
            state.report
        )
