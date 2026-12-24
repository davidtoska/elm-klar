module Page.Home exposing (Model, Msg, Out(..), enter, init, update, view)

{-| Screen 2, the dashboard (H22): the row of tiles and charts of the person's role. Each tile and
chart has its own `Remote` and its own retry, so one that fails leaves the others standing. A tile
is a link to the list it counts; a bar that stands for records opens them.
-}

import Api exposing (Failure)
import Api.Reports as Reports exposing (Board, Tile)
import Context exposing (Context)
import Copy
import Copy.Quotation
import Copy.Reports as T
import Copy.Shell as Shell
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat
import Klar.Theme as Theme
import Route


type alias Model =
    { board : Remote Board
    , tiles : Dict String (Remote Tile)
    , charts : Dict String (Remote Reports.Chart)
    }


type Msg
    = BoardReply (Result Failure Board)
    | TileReply String (Result Failure Tile)
    | ChartReply String (Result Failure Reports.Chart)
    | Retry String String
    | RetryAll
    | Selected String Int


{-| `Open` is a list to go to: its kind and its query.
-}
type Out
    = Stay
    | Open String String
    | SignedOut Failure


init : Model
init =
    { board = Remote.NotAsked, tiles = Dict.empty, charts = Dict.empty }


enter : (String -> String) -> Model -> ( Model, Cmd Msg )
enter scope model =
    ( { model | board = Remote.refresh model.board }, Api.get (scope "dashboard") Reports.boardDecoder BoardReply )


update : (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update scope msg model =
    case msg of
        BoardReply (Ok board) ->
            let
                refreshed old ids =
                    ids |> List.map (\id -> ( id, Remote.refresh (state id old) )) |> Dict.fromList
            in
            ( { model | board = Remote.Loaded board, tiles = refreshed model.tiles board.tiles, charts = refreshed model.charts board.charts }
            , Cmd.batch (List.map (tileCmd scope) board.tiles ++ List.map (chartCmd scope) board.charts)
            , Stay
            )

        BoardReply (Err failure) ->
            ( { model | board = Remote.settle model.board (Err (Api.failureProblem failure)) }, Cmd.none, signedOut failure )

        TileReply id result ->
            ( { model | tiles = put id result model.tiles }, Cmd.none, outOf result )

        ChartReply id result ->
            ( { model | charts = put id result model.charts }, Cmd.none, outOf result )

        Retry "tile" id ->
            ( { model | tiles = again id model.tiles }, tileCmd scope id, Stay )

        Retry _ id ->
            ( { model | charts = again id model.charts }, chartCmd scope id, Stay )

        RetryAll ->
            enter scope model |> (\( next, cmd ) -> ( next, cmd, Stay ))

        Selected id index ->
            case Remote.toMaybe (state id model.charts) |> Maybe.andThen (.points >> List.drop index >> List.head) of
                Just point ->
                    if point.kind == "" then
                        ( model, Cmd.none, Stay )

                    else
                        ( model, Cmd.none, Open point.kind point.query )

                Nothing ->
                    ( model, Cmd.none, Stay )


state : String -> Dict String (Remote a) -> Remote a
state id =
    Dict.get id >> Maybe.withDefault Remote.NotAsked


again : String -> Dict String (Remote a) -> Dict String (Remote a)
again id remotes =
    Dict.insert id (Remote.refresh (state id remotes)) remotes


put : String -> Result Failure a -> Dict String (Remote a) -> Dict String (Remote a)
put id result remotes =
    Dict.insert id (Remote.settle (state id remotes) (Result.mapError Api.failureProblem result)) remotes


outOf : Result Failure a -> Out
outOf result =
    case result of
        Err failure ->
            signedOut failure

        Ok _ ->
            Stay


signedOut : Failure -> Out
signedOut failure =
    if failure.status == 401 then
        SignedOut failure

    else
        Stay


tileCmd : (String -> String) -> String -> Cmd Msg
tileCmd scope id =
    Api.get (scope ("dashboard/" ++ id)) Reports.tileDecoder (TileReply id)


chartCmd : (String -> String) -> String -> Cmd Msg
chartCmd scope id =
    Api.get (scope ("dashboard-charts/" ++ id)) Reports.chartDecoder (ChartReply id)


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        stale names remotes =
            Dict.toList remotes |> List.concatMap (\( id, remote ) -> Remote.staleIn (names locale id) remote)
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Shell.welcome locale ctx.user.actor.name)
            , PageHeader.subtitle (T.homeIntro locale)
            , PageHeader.actions [ Button.view [ Button.secondary, Button.id "home-refresh", Button.icon Icon.refresh, Button.onClick RetryAll, Button.settings settings ] (Copy.refresh locale) ]
            ]
        , Alert.stale [ Alert.settings settings ] RetryAll (stale T.tile model.tiles ++ stale T.chart model.charts)
        , Layout.stack [ Layout.gap 6 ]
            (RemoteView.view [ RemoteView.id "home-board", RemoteView.onRetry RetryAll, RemoteView.settings settings ]
                model.board
                (\board ->
                    [ Layout.stack [ Layout.gap 4 ]
                        [ if isEmptyCompany model then
                            EmptyState.view
                                [ EmptyState.settings settings
                                , EmptyState.title (T.noOrdersYet locale)
                                , EmptyState.description (T.noOrdersBody locale)
                                , EmptyState.actions
                                    (if ctx.user.actor.role == "sales" then
                                        [ Button.view [ Button.primary, Button.href (Link.internal (Route.href (Route.forKind ctx.user.actor.org "quotations"))), Button.settings settings ] (Copy.Quotation.newQuotation locale) ]

                                     else
                                        []
                                    )
                                ]

                          else
                            Html.text ""
                        , Layout.grid [ Layout.minColumn 220, Layout.gap 4 ] (List.map (tileView ctx model) board.tiles)
                        , Layout.grid [ Layout.minColumn 340, Layout.gap 4 ] (List.map (\id -> Card.view [] [ chartView ctx id (state id model.charts) ]) board.charts)
                        ]
                    ]
                )
            )
        ]


{-| A new organisation: the sales row without an open order and without a week of intake.
-}
isEmptyCompany : Model -> Bool
isEmptyCompany model =
    case ( Remote.toMaybe (state "open-orders" model.tiles), Remote.toMaybe (state "intake-shipped" model.charts) ) of
        ( Just tile, Just chart ) ->
            tile.total == 0 && List.all (.values >> List.all (\v -> Maybe.withDefault 0 v == 0)) chart.points

        _ ->
            False


tileView : Context -> Model -> String -> Html Msg
tileView ctx model id =
    let
        remote =
            state id model.tiles

        percent bp =
            Format.percent ctx.locale 1 (toFloat bp / 10000)

        shown tile =
            case ( tile.unit, tile.value ) of
                ( _, Nothing ) ->
                    [ Stat.value "–", Stat.caption (T.nothingToMeasure ctx.locale) ]

                ( "nok", Just minor ) ->
                    [ Stat.int (round (toFloat minor / 100)), Stat.unit "kr", Stat.caption (T.tileCaption ctx.locale id tile.total) ]

                ( "percent", Just bp ) ->
                    [ Stat.value (percent bp), Stat.caption (T.tileCaption ctx.locale id tile.total) ]

                ( _, Just count ) ->
                    [ Stat.int count, Stat.caption (T.tileCaption ctx.locale id tile.total) ]

        change tile =
            Maybe.map2 (\now before -> [ Stat.deltaPoints (toFloat (now - before) / 100), Stat.deltaLabel (T.againstLastMonth ctx.locale) ]) tile.value tile.previous
                |> Maybe.withDefault []
    in
    Stat.view
        [ Stat.id ("tile-" ++ id)
        , Stat.label (T.tile ctx.locale id)
        , Stat.settings ctx.settings
        , Stat.onRetry (Retry "tile" id)
        , Stat.remote remote
            (\tile ->
                Stat.href (Link.internal (listHref ctx tile.kind tile.query))
                    :: shown tile
                    ++ change tile
            )
        ]


{-| The address of a list: the server's kind of a stock level is the client's page "stock".
-}
listHref : Context -> String -> String -> String
listHref ctx kind query =
    Route.listHref ctx.user.actor.org kind query


chartView : Context -> String -> Remote Reports.Chart -> Html Msg
chartView ctx id remote =
    let
        locale =
            ctx.locale

        total =
            Remote.toMaybe remote |> Maybe.map .total |> Maybe.withDefault 0

        clickable =
            Remote.toMaybe remote |> Maybe.map (.points >> List.any (\p -> p.kind /= "")) |> Maybe.withDefault False

        common =
            [ Chart.id ("chart-" ++ id)
            , Chart.title (T.chart locale id)
            , Chart.description (T.chartNote locale id total)
            , Chart.settings ctx.settings
            , Chart.onRetry (Retry "chart" id)
            , Chart.emptyText (T.emptyChart locale)
            ]

        selecting =
            if clickable then
                [ Chart.onSelect (Selected id) ]

            else
                []

        scaled unit v =
            if unit == "nok" then
                v / 100000

            else
                v

        seriesOf chart =
            List.indexedMap (\i name -> Chart.seriesMaybe (T.series locale name) (List.map (.values >> List.drop i >> List.head >> Maybe.andThen identity >> Maybe.map (scaled chart.unit)) chart.points)) chart.series

        -- Counts: no "0.4" between two whole orders on the axis.
        whole =
            Chart.valueFormat
                (\v ->
                    if toFloat (round v) == v then
                        Format.int locale (round v)

                    else
                        ""
                )

        numbers =
            Chart.valueFormat (\v -> Format.decimalUpTo locale 1 v)

        byDay =
            Remote.map (\chart -> Chart.byDate (List.filterMap (.label >> Date.fromIso) chart.points) (seriesOf chart)) remote

        byName name =
            Remote.map (\chart -> Chart.byCategory (List.map (.label >> name) chart.points) (seriesOf chart)) remote
    in
    case id of
        "intake-shipped" ->
            Chart.comboRemote (numbers :: common)
                (Remote.map
                    (\chart ->
                        Chart.byDate (List.filterMap (.label >> Date.fromIso) chart.points)
                            (seriesOf chart
                                |> List.indexedMap
                                    (\i s ->
                                        if i == 0 then
                                            Chart.asBars s

                                        else
                                            Chart.asLine s
                                    )
                            )
                    )
                    remote
                )

        "on-time" ->
            Chart.gaugeRemote
                (common
                    ++ [ Chart.valueFormat (\v -> Format.percent locale 1 (v / 100))
                       , Chart.thresholds [ { upTo = 80, label = T.below locale, tone = Theme.Danger }, { upTo = 90, label = T.close locale, tone = Theme.Warning }, { upTo = 100, label = T.good locale, tone = Theme.Success } ]
                       ]
                )
                (Remote.map (.points >> List.head >> Maybe.andThen (.values >> List.head) >> Maybe.andThen identity >> Maybe.withDefault (0 / 0)) remote)

        "late-reasons" ->
            Chart.barRemote (Chart.horizontal :: Chart.valueLabels :: whole :: common ++ selecting) (byName (T.code locale))

        "returns-cause" ->
            Chart.barRemote (Chart.horizontal :: Chart.valueLabels :: whole :: common ++ selecting) (byName (T.code locale))

        "purchases-supplier" ->
            Chart.barRemote (Chart.horizontal :: numbers :: common ++ selecting) (byName identity)

        "receivables-aged" ->
            Chart.barRemote (Chart.horizontal :: Chart.stacked :: numbers :: common ++ selecting) (byName identity)

        "booked-hours" ->
            Chart.barRemote (Chart.horizontal :: Chart.stacked :: Chart.unit "h" :: common) (byName identity)

        "picks-hour" ->
            Chart.barRemote (whole :: common) (byName identity)

        "cash-in" ->
            Chart.barRemote (numbers :: common) byDay

        "supplier-on-time" ->
            Chart.lineRemote (Chart.unit "%" :: Chart.yMin 0 :: Chart.yMax 100 :: common) byDay

        _ ->
            Chart.lineRemote (Chart.includeZero :: whole :: common) byDay
