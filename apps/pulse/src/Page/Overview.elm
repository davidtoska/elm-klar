module Page.Overview exposing (Model, Msg, init, subscriptions, update, urlChanged, view)

{-| Screen 2: the first screen. Four tiles (each its own request and its own failure), the health matrix of
the last 24 hours with the worst service first, the platform's request and error lines under the one time
range, and the last deploys. The "For you" row, the open incidents and who is on call now are in `Page.Overview.ForYou` (S19). The range is in the address; pausing stops every request of the page.
-}

import Api
import Api.Telemetry as Telemetry exposing (Matrix, OverviewDeploy, Query, Tile)
import Context exposing (Context, Out(..))
import Copy
import Copy.Observe as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Chart as Chart
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Overview.ForYou as ForYou
import Route
import Time
import TimeRange exposing (Range)
import Ui
import Ui.RangeBar as RangeBar
import Ui.Signals as Signals


type alias Model =
    { range : Range
    , bar : RangeBar.State
    , paused : Bool
    , gen : Int
    , tiles : Dict String (Remote Tile)
    , matrix : Remote Matrix
    , requests : Remote Query
    , errors : Remote Query
    , deploys : Remote (List OverviewDeploy)
    , forYou : ForYou.Model
    , answeredAt : Maybe Time.Posix
    }


type Msg
    = RangeChanged Range
    | BarMsg RangeBar.Msg
    | PickPoint Int
    | TogglePause
    | Tick Time.Posix
    | GotTile String (Result Remote.Problem Tile)
    | GotMatrix (Result Remote.Problem Matrix)
    | GotSeries Int String (Result Remote.Problem Query)
    | GotDeploys (Result Remote.Problem (List OverviewDeploy))
    | Retry
    | RetryTile String
    | PickCell Int
    | ForYouMsg ForYou.Msg


tileNames : List String
tileNames =
    [ "incidents", "alerts", "errorRate", "latency" ]


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        model =
            { range = TimeRange.fromQuery query
            , bar = RangeBar.init
            , paused = False
            , gen = 0
            , answeredAt = Nothing
            , tiles = Dict.fromList (List.map (\n -> ( n, Remote.Loading )) tileNames)
            , matrix = Remote.Loading
            , requests = Remote.Loading
            , errors = Remote.Loading
            , deploys = Remote.Loading
            , forYou = forYou
            }

        ( forYou, forYouCmd ) =
            ForYou.init ctx
    in
    ( model, Cmd.batch [ fetchStatic ctx, fetchSeries ctx model, Cmd.map ForYouMsg forYouCmd ], [] )


fetchStatic : Context -> Cmd Msg
fetchStatic ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    Cmd.batch
        (Telemetry.matrix l GotMatrix
            :: Telemetry.overviewDeploys l GotDeploys
            :: List.map (fetchTile ctx) tileNames
        )


fetchTile : Context -> String -> Cmd Msg
fetchTile ctx name =
    Telemetry.tile (Settings.locale ctx.settings) name (GotTile name)


fetchSeries : Context -> Model -> Cmd Msg
fetchSeries ctx model =
    let
        span =
            TimeRange.bounds (Signals.nowOf ctx.settings) model.range

        ask metric =
            Telemetry.query (Settings.locale ctx.settings)
                { metric = metric, services = [], since = span.since, until = span.until, compare = model.range.compare }
                (GotSeries model.gen metric)
    in
    Cmd.batch [ ask "requests", ask "error_rate" ]


{-| The address changed by itself (Back, a link): read the range again.
-}
urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    let
        range =
            TimeRange.fromQuery query
    in
    if range == model.range then
        ( model, Cmd.none, [] )

    else
        newRange ctx range model |> (\( m, c ) -> ( m, c, [] ))


newRange : Context -> Range -> Model -> ( Model, Cmd Msg )
newRange ctx range model =
    let
        next =
            { model | range = range, gen = model.gen + 1, requests = Remote.refresh model.requests, errors = Remote.refresh model.errors }
    in
    ( next, fetchSeries ctx next )


subscriptions : Model -> Sub Msg
subscriptions model =
    case ( model.paused, TimeRange.refreshMillis model.range.refresh ) of
        ( False, Just ms ) ->
            Time.every ms Tick

        _ ->
            Sub.none


answered : Context -> Result e a -> Maybe Time.Posix -> Maybe Time.Posix
answered ctx result before =
    case result of
        Ok _ ->
            Just (Signals.nowOf ctx.settings)

        Err _ ->
            before


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ForYouMsg inner ->
            ForYou.update ctx inner model.forYou |> (\( f, c, outs ) -> ( { model | forYou = f }, Cmd.map ForYouMsg c, outs ))

        RangeChanged range ->
            let
                ( next, cmd ) =
                    newRange ctx range model
            in
            ( next, cmd, [ Replace (address range) ] )

        BarMsg inner ->
            let
                ( bar, barCmd, picked ) =
                    RangeBar.update ctx.settings model.range inner model.bar

                shown =
                    { model | bar = bar }
            in
            case picked of
                Just range ->
                    newRange ctx range shown |> (\( m, c ) -> ( m, Cmd.batch [ c, Cmd.map BarMsg barCmd ], [ Replace (address range) ] ))

                Nothing ->
                    ( shown, Cmd.map BarMsg barCmd, [] )

        PickPoint index ->
            case Maybe.andThen (\centre -> TimeRange.narrow (Signals.nowOf ctx.settings) centre model.range) (Signals.pickedAt model.requests index) of
                Just range ->
                    newRange ctx range model |> (\( m, c ) -> ( m, c, [ Replace (address range) ] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        TogglePause ->
            ( { model | paused = not model.paused }, Cmd.none, [] )

        Tick _ ->
            if model.paused || Remote.isRefreshing model.requests || Remote.isRefreshing model.errors then
                ( model, Cmd.none, [] )

            else
                refreshAll ctx model

        Retry ->
            refreshAll ctx model

        RetryTile name ->
            ( { model | tiles = Dict.update name (Maybe.map Remote.refresh) model.tiles }, fetchTile ctx name, [] )

        GotTile name result ->
            let
                ( remote, ended ) =
                    Api.settle (Dict.get name model.tiles |> Maybe.withDefault Remote.Loading) result
            in
            ( { model | tiles = Dict.insert name remote model.tiles }, Cmd.none, endOf ended )

        GotMatrix result ->
            Api.settle model.matrix result |> (\( r, ended ) -> ( { model | matrix = r }, Cmd.none, endOf ended ))

        GotDeploys result ->
            Api.settle model.deploys result |> (\( r, ended ) -> ( { model | deploys = r }, Cmd.none, endOf ended ))

        GotSeries gen metric result ->
            if gen /= model.gen then
                ( model, Cmd.none, [] )

            else if metric == "requests" then
                -- the time of the last good answer, shown beside the stale notice (offline keeps old numbers)
                Api.settle model.requests result |> (\( r, ended ) -> ( { model | requests = r, answeredAt = answered ctx result model.answeredAt }, Cmd.none, endOf ended ))

            else
                Api.settle model.errors result |> (\( r, ended ) -> ( { model | errors = r }, Cmd.none, endOf ended ))

        PickCell index ->
            case List.drop (index // 24) (sortedRows model.matrix) |> List.head of
                Just row ->
                    ( model, Cmd.none, [ Go (Route.Service row.key) ] )

                Nothing ->
                    ( model, Cmd.none, [] )


endOf : Bool -> List Out
endOf ended =
    if ended then
        [ SessionEnded ]

    else
        []


refreshAll : Context -> Model -> ( Model, Cmd Msg, List Out )
refreshAll ctx model =
    let
        ( forYou, forYouCmd ) =
            ForYou.refresh ctx model.forYou

        next =
            { model
                | tiles = Dict.map (\_ r -> Remote.refresh r) model.tiles
                , matrix = Remote.refresh model.matrix
                , deploys = Remote.refresh model.deploys
                , requests = Remote.refresh model.requests
                , errors = Remote.refresh model.errors
                , forYou = forYou
            }
    in
    ( next, Cmd.batch [ fetchStatic ctx, fetchSeries ctx next, Cmd.map ForYouMsg forYouCmd ], [] )


address : Range -> String
address range =
    case TimeRange.toQuery range of
        "" ->
            "/"

        query ->
            "/?" ++ query


sortedRows : Remote Matrix -> List Telemetry.MatrixRow
sortedRows matrix =
    case Remote.toMaybe matrix of
        Just m ->
            List.sortBy (\row -> -(row.cells |> List.filterMap identity |> List.maximum |> Maybe.withDefault 0)) m.rows

        Nothing ->
            []



-- VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header = PageHeader.view [ PageHeader.title (Copy.navOverview l), PageHeader.subtitle (Copy.overviewLead l) ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            [ Alert.stale [ Alert.settings ctx.settings ]
                Retry
                (List.concat
                    [ Remote.staleIn (Copy.matrixTitle l) model.matrix
                    , Remote.staleIn (Copy.signalRequests l) model.requests
                    , Remote.staleIn (Copy.signalErrorRate l) model.errors
                    ]
                )
            , case ( Remote.isStale model.requests || Remote.isStale model.errors || Remote.isStale model.matrix, model.answeredAt ) of
                ( True, Just at ) ->
                    Text.caption (Copy.lastAnswer l (Settings.time ctx.settings at))

                _ ->
                    Html.text ""
            , Html.map ForYouMsg (ForYou.view ctx model.forYou)
            , tiles ctx model
            , RangeBar.view ctx.settings { range = model.range, paused = model.paused, state = model.bar, onRange = RangeChanged, onPause = TogglePause, onBar = BarMsg }
            , if model.paused then
                Text.caption (Copy.pausedNote l)

              else
                Html.text ""
            , Layout.grid [ Layout.columns 2, Layout.minColumn 300, Layout.gap 4 ]
                [ Signals.lineView ctx.settings { id = "chart-requests", title = Copy.signalRequests l, unit = "", retry = Retry, onPick = Just PickPoint } (Copy.previousSuffix l) model.requests
                , Signals.lineView ctx.settings { id = "chart-errors", title = Copy.signalErrorRate l, unit = "%", retry = Retry, onPick = Just PickPoint } (Copy.previousSuffix l) model.errors
                ]
            , matrixView ctx model
            , recentChanges ctx model
            ]
    , overlays = []
    }


tiles : Context -> Model -> Html Msg
tiles ctx model =
    let
        l =
            Settings.locale ctx.settings

        remote name =
            Dict.get name model.tiles |> Maybe.withDefault Remote.NotAsked

        count name label route =
            Stat.view
                ([ Stat.id ("tile-" ++ name)
                 , Stat.label label
                 , Stat.onRetry (RetryTile name)
                 , Stat.remote (remote name) (\t -> [ Stat.int (round (Maybe.withDefault 0 t.value)) ])
                 , Stat.settings ctx.settings
                 ]
                    ++ (if Route.permission route |> Maybe.map ctx.can |> Maybe.withDefault True then
                            [ Stat.href (Link.internal (Route.href route)) ]

                        else
                            []
                       )
                )

        measured name label places unit =
            Stat.view
                [ Stat.id ("tile-" ++ name)
                , Stat.label label
                , Stat.onRetry (RetryTile name)
                , Stat.remote (remote name)
                    (\t ->
                        case t.value of
                            Just v ->
                                [ Stat.decimal places v
                                , Stat.unit unit
                                , Stat.lowerIsBetter
                                , Stat.trend t.trend
                                ]
                                    ++ (case t.previous of
                                            Just p ->
                                                [ Stat.change { current = v, previous = p } ]

                                            Nothing ->
                                                []
                                       )

                            Nothing ->
                                [ Stat.value Copy.dash ]
                    )
                , Stat.settings ctx.settings
                ]
    in
    Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
        [ count "incidents" (Copy.tileIncidents l) Route.Incidents
        , count "alerts" (Copy.tileAlerts l) Route.Inbox
        , measured "errorRate" (Copy.tileErrorRate l) 2 "%"
        , measured "latency" (Copy.tileLatency l) 0 "ms"
        ]


matrixView : Context -> Model -> Html Msg
matrixView ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Chart.heatmapRemote
        [ Chart.id "health-matrix"
        , Chart.title (Copy.matrixTitle l)
        , Chart.ariaLabel (Copy.matrixAria l)
        , Chart.unit "%"
        , Chart.onSelect PickCell
        , Chart.onRetry Retry
        , Chart.settings ctx.settings
        ]
        (Remote.map
            (\m ->
                Chart.grid
                    { rows = List.map .name (sortedRowsOf m)
                    , columns = List.map (Settings.time ctx.settings) m.hours
                    , cells = List.map .cells (sortedRowsOf m)
                    }
            )
            model.matrix
        )


sortedRowsOf : Matrix -> List Telemetry.MatrixRow
sortedRowsOf m =
    sortedRows (Remote.Loaded m)


recentChanges : Context -> Model -> Html Msg
recentChanges ctx model =
    let
        l =
            Settings.locale ctx.settings

        row d =
            ( String.fromInt d.id
            , ListItem.view
                ([ ListItem.href (Route.href (Route.Service d.serviceKey))
                 , ListItem.secondary (d.versionTag ++ " · " ++ d.authorName ++ " · " ++ Ui.timeText ctx.settings d.at)
                 ]
                    ++ (if d.followedByFault then
                            [ ListItem.accent Theme.Danger
                            , ListItem.trailing [ Badge.view [ Badge.tone Theme.Danger, Badge.settings ctx.settings ] (Copy.followedByFault l) ]
                            ]

                        else
                            []
                       )
                )
                d.serviceName
            )
    in
    Layout.stack [ Layout.gap 2 ]
        [ Text.headingAt 2 (Copy.recentChanges l)
        , ListItem.viewRemote
            [ ListItem.ariaLabel (Copy.overviewDeploysAria l)
            , ListItem.listId "recent-changes"
            , ListItem.onRetry Retry
            , ListItem.settings ctx.settings
            ]
            (Remote.map (List.map row) model.deploys)
        ]
