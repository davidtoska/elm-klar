module Page.Overview exposing (Model, Msg, failure, init, update, view)

{-| Screen 2: service health tiles, open incidents, firing rules and the error rate of the
last 24 hours. The overview and the chart load on their own and retry on their own.
-}

import Api exposing (Failure, Overview, Series)
import Dict
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Metrics as Metrics
import Route
import Session exposing (Context, tr)


type alias Model =
    { overview : Remote Overview
    , errors : Remote (List Series)
    , table : Table.State Int
    }


type Msg
    = GotOverview (Result Failure Overview)
    | GotErrors (Result Failure (List Series))
    | Reload
    | TableMsg Table.Msg


init : ( Model, Cmd Msg )
init =
    load { overview = Remote.Loading, errors = Remote.Loading, table = Table.init "overview-incidents" }


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | overview = Remote.refresh model.overview, errors = Remote.refresh model.errors }
    , Cmd.batch
        [ Api.get "/overview" Api.overviewDecoder GotOverview
        , Api.get "/metrics/series?metric=error_rate_percent&step=1800" Api.seriesListDecoder GotErrors
        ]
    )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotOverview (Err f) ->
            Just f

        GotErrors (Err f) ->
            Just f

        _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotOverview result ->
            ( { model | overview = Remote.settle model.overview (Result.mapError Api.failureProblem result) }, Cmd.none )

        GotErrors result ->
            ( { model | errors = Remote.settle model.errors (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            load model

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd )


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            tr ctx.settings
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t "Overview" "Oversikt")
            , PageHeader.subtitle (t "Northwind Platform, the last hour" "Northwind Platform, siste time")
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings ctx.settings ] (t "Refresh" "Oppdater") ]
            ]
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "overview-tiles", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                model.overview
                (\overview ->
                    [ Text.heading (t "Service health" "Tjenestehelse")
                    , Stat.row (List.map (tile ctx overview) overview.services)
                    , Card.view [ Card.title (t "Firing rules" "Utløste regler"), Card.headingLevel 2 ]
                        [ if List.isEmpty overview.firing then
                            Text.paragraph (t "No alert rule is firing." "Ingen varslingsregel er utløst.")

                          else
                            Layout.stack [ Layout.gap 2 ]
                                (List.map
                                    (\f ->
                                        Layout.row [ Layout.gap 2, Layout.alignCenter ]
                                            [ Badge.status (Session.severityTone f.severity) f.severity
                                            , Text.paragraph (f.name ++ " · " ++ f.service ++ " · " ++ f.metric ++ " = " ++ String.fromFloat f.value)
                                            ]
                                    )
                                    overview.firing
                                )
                        ]
                    , Card.view [ Card.title (t "Open incidents" "Åpne hendelser"), Card.headingLevel 2 ]
                        [ Table.view TableMsg
                            [ Table.rowId Ids.int .id
                            , Table.rowLabel .title
                            , Table.ariaLabel (t "Open incidents" "Åpne hendelser")
                            , Table.columns
                                [ Table.custom (Table.columnId "title") (t "Title" "Tittel") (\i -> Link.view [] (Link.internal (Route.toPath (Route.IncidentShow i.id))) i.title) [ Table.minWidth 240 ]
                                , Table.badge (Table.columnId "severity") (t "Severity" "Alvorlighet") (\i -> ( Session.severityTone i.severity, i.severity )) []
                                , Table.status (Table.columnId "status") "Status" (\i -> ( Session.statusTone i.status, i.status )) []
                                , Table.text (Table.columnId "service") (t "Service" "Tjeneste") .serviceName []
                                , Table.text (Table.columnId "started") (t "Started" "Startet") (.startedAt >> Session.timeText) []
                                ]
                            , Table.remote (Remote.Loaded overview.openIncidents)
                            , Table.settings ctx.settings
                            , Table.emptyState [ EmptyState.title (t "No open incidents" "Ingen åpne hendelser") ]
                            ]
                            model.table
                        ]
                    ]
                )
            )
        , Card.view [ Card.title (t "Error rate, last 24 hours" "Feilrate, siste døgn"), Card.headingLevel 2 ]
            [ Metrics.chart ctx { title = t "Error rate" "Feilrate", unit = "%", id = "overview-error-rate", onRetry = Reload } model.errors ]
        ]


tile : Context -> Overview -> Api.Service -> Html Msg
tile ctx overview service =
    let
        rate =
            Dict.get service.key overview.errorRates |> Maybe.withDefault 0

        tone =
            if rate >= 2 || service.openIncidents > 0 then
                Theme.Danger

            else if rate >= 1 then
                Theme.Warning

            else
                Theme.Success
    in
    Stat.view
        [ Stat.label service.name
        , Stat.decimal 2 rate
        , Stat.unit (tr ctx.settings "% errors" "% feil")
        , Stat.caption
            (String.fromInt service.openIncidents ++ tr ctx.settings " open incidents" " åpne hendelser")
        , Stat.deltaTone tone
        , Stat.settings ctx.settings
        ]
