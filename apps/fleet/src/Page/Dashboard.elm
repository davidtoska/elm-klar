module Page.Dashboard exposing (Config, Model, Msg, enter, failure, init, refresh, update, view)

{-| Operations today (screen 2): six tiles, a second row, four charts and the routes most at risk.
Every part has its own `Remote` and its own endpoint (`Api.Dashboard`), so one that fails shows its
own retry and the rest stay drawn. The depot picker narrows all of them.
-}

import Api exposing (Failure)
import Api.Dashboard as Dash exposing (AtRisk, Hour, Manager, OnTime, Status, Tiles)
import Context exposing (Context)
import Copy
import Copy.Dashboard as Words
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Stat as Stat
import Klar.Theme as Theme
import Route


type alias Config =
    { context : Context, userName : String }


type Part
    = PTiles
    | POnTime
    | PStatus
    | PHourly
    | PAtRisk
    | PManager


type alias Model =
    { depot : Select.State Int
    , depots : Remote (List Api.Depot)
    , tiles : Remote Tiles
    , onTime : Remote OnTime
    , status : Remote Status
    , hourly : Remote (List Hour)
    , atRisk : Remote (List AtRisk)
    , manager : Remote Manager
    }


type Msg
    = GotDepots (Result Failure (List Api.Depot))
    | DepotMsg (Select.Msg Int)
    | GotTiles (Result Failure Tiles)
    | GotOnTime (Result Failure OnTime)
    | GotStatus (Result Failure Status)
    | GotHourly (Result Failure (List Hour))
    | GotAtRisk (Result Failure (List AtRisk))
    | GotManager (Result Failure Manager)
    | Retry Part
    | Refresh
    | SegmentPicked Int


init : Model
init =
    { depot = Select.init "dashboard-depot" |> Select.setValue (Just 0)
    , depots = Remote.NotAsked
    , tiles = Remote.NotAsked
    , onTime = Remote.NotAsked
    , status = Remote.NotAsked
    , hourly = Remote.NotAsked
    , atRisk = Remote.NotAsked
    , manager = Remote.NotAsked
    }


depotOf : Model -> Int
depotOf model =
    Select.value model.depot |> Maybe.withDefault 0


{-| The message of the Refresh button, for the live feed.
-}
refresh : Msg
refresh =
    Refresh


{-| Opening the page asks for everything again; what is on screen stays until the answers come.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    ( { model
        | depots = Remote.refresh model.depots
        , tiles = Remote.refresh model.tiles
        , onTime = Remote.refresh model.onTime
        , status = Remote.refresh model.status
        , hourly = Remote.refresh model.hourly
        , atRisk = Remote.refresh model.atRisk
        , manager = Remote.refresh model.manager
      }
    , Cmd.batch (Api.get "/api/depots" Api.depotsDecoder GotDepots :: List.map (load (depotOf model)) allParts)
    )


allParts : List Part
allParts =
    [ PTiles, POnTime, PStatus, PHourly, PAtRisk, PManager ]


load : Int -> Part -> Cmd Msg
load depot part =
    case part of
        PTiles ->
            Api.get (Dash.url "tiles" depot) Dash.tilesDecoder GotTiles

        POnTime ->
            Api.get (Dash.url "on-time" depot) Dash.onTimeDecoder GotOnTime

        PStatus ->
            Api.get (Dash.url "status" depot) Dash.statusDecoder GotStatus

        PHourly ->
            Api.get (Dash.url "hourly" depot) Dash.hourlyDecoder GotHourly

        PAtRisk ->
            Api.get (Dash.url "at-risk" depot) Dash.atRiskDecoder GotAtRisk

        PManager ->
            Api.get (Dash.url "manager" depot) Dash.managerDecoder GotManager


refreshPart : Part -> Model -> Model
refreshPart part model =
    case part of
        PTiles ->
            { model | tiles = Remote.refresh model.tiles }

        POnTime ->
            { model | onTime = Remote.refresh model.onTime }

        PStatus ->
            { model | status = Remote.refresh model.status }

        PHourly ->
            { model | hourly = Remote.refresh model.hourly }

        PAtRisk ->
            { model | atRisk = Remote.refresh model.atRisk }

        PManager ->
            { model | manager = Remote.refresh model.manager }


{-| The failure of an answer, so that Main can end the session on a 401.
-}
failure : Msg -> Maybe Failure
failure msg =
    let
        err result =
            case result of
                Err f ->
                    Just f

                Ok _ ->
                    Nothing
    in
    case msg of
        GotDepots r ->
            err r

        GotTiles r ->
            err r

        GotOnTime r ->
            err r

        GotStatus r ->
            err r

        GotHourly r ->
            err r

        GotAtRisk r ->
            err r

        GotManager r ->
            err r

        _ ->
            Nothing


{-| The third value is an address to go to (a slice of the donut opens the orders list).
-}
update : Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update msg model =
    let
        settle remote result =
            Remote.settle remote (Result.mapError Api.failureProblem result)

        quiet next =
            ( next, Cmd.none, Nothing )
    in
    case msg of
        GotDepots result ->
            quiet { model | depots = settle model.depots result }

        GotTiles result ->
            quiet { model | tiles = settle model.tiles result }

        GotOnTime result ->
            quiet { model | onTime = settle model.onTime result }

        GotStatus result ->
            quiet { model | status = settle model.status result }

        GotHourly result ->
            quiet { model | hourly = settle model.hourly result }

        GotAtRisk result ->
            quiet { model | atRisk = settle model.atRisk result }

        GotManager result ->
            quiet { model | manager = settle model.manager result }

        Retry part ->
            ( refreshPart part model, load (depotOf model) part, Nothing )

        Refresh ->
            let
                ( next, cmd ) =
                    enter model
            in
            ( next, cmd, Nothing )

        DepotMsg inner ->
            let
                ( depot, cmd ) =
                    Select.update inner model.depot

                next =
                    { model | depot = depot }
            in
            if Select.value depot /= Select.value model.depot then
                ( List.foldl refreshPart next allParts
                , Cmd.batch (Cmd.map DepotMsg cmd :: List.map (load (depotOf next)) allParts)
                , Nothing
                )

            else
                ( next, Cmd.map DepotMsg cmd, Nothing )

        SegmentPicked index ->
            case ( Remote.toMaybe model.status |> Maybe.andThen (\s -> List.drop index s.items |> List.head), depotOf model ) of
                ( Just count, depot ) ->
                    let
                        day =
                            Remote.toMaybe model.status |> Maybe.map .date |> Maybe.withDefault ""
                    in
                    ( model
                    , Cmd.none
                    , Just
                        ("/orders?status="
                            ++ count.key
                            ++ "&from="
                            ++ day
                            ++ "&to="
                            ++ day
                            ++ (if depot > 0 then
                                    "&depot=" ++ String.fromInt depot

                                else
                                    ""
                               )
                        )
                    )

                _ ->
                    quiet model



-- VIEW


view : Config -> Model -> Html Msg
view config model =
    let
        ctx =
            config.context

        settings =
            ctx.settings

        locale =
            ctx.locale

        depotName =
            Remote.toMaybe model.depots
                |> Maybe.andThen (List.filter (\d -> Just d.id == Select.value model.depot) >> List.head)
                |> Maybe.map .name
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.dashboard locale)
            , PageHeader.subtitle (Copy.welcomeBack locale config.userName)
            , PageHeader.actions
                [ Select.view DepotMsg
                    [ Select.label (Words.word locale "depot")
                    , Select.options
                        (Select.option 0 (Words.word locale "allDepots")
                            :: (Remote.toMaybe model.depots |> Maybe.withDefault [] |> List.map (\d -> Select.option d.id d.name))
                        )
                    , Select.settings settings
                    ]
                    model.depot
                , Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings settings ] (Copy.refresh locale)
                ]
            ]
        , staleNotice ctx model
        , emptyDay ctx model depotName
        , Stat.row (firstRow ctx model)
        , Stat.row (secondRow ctx model)
        , Layout.grid [ Layout.gap 4, Layout.minColumn 420 ]
            [ chartCard ctx "onTimeChart" (onTimeChart ctx model)
            , chartCard ctx "statusChart" (statusChart ctx model)
            , chartCard ctx "hourlyChart" (hourlyChart ctx model)
            , chartCard ctx "gaugeChart" (gauge ctx model)
            ]
        , Card.view [ Card.title (Words.word locale "atRisk"), Card.headingLevel 2, Card.flush ] [ atRiskList ctx model ]
        ]


staleNotice : Context -> Model -> Html Msg
staleNotice ctx model =
    Alert.stale [ Alert.settings ctx.settings ]
        Refresh
        (List.concat
            [ Remote.staleIn (Words.partName ctx.locale "tiles") model.tiles
            , Remote.staleIn (Words.partName ctx.locale "onTime") model.onTime
            , Remote.staleIn (Words.partName ctx.locale "status") model.status
            , Remote.staleIn (Words.partName ctx.locale "hourly") model.hourly
            , Remote.staleIn (Words.partName ctx.locale "atRisk") model.atRisk
            , Remote.staleIn (Words.partName ctx.locale "manager") model.manager
            ]
        )


{-| An empty depot day (no routes today for the chosen depot) says so and points at the plan.
-}
emptyDay : Context -> Model -> Maybe String -> Html Msg
emptyDay ctx model depotName =
    case ( Remote.toMaybe model.tiles, depotName ) of
        ( Just tiles, Just name ) ->
            if tiles.routes == 0 && Select.value model.depot /= Just 0 then
                Alert.viewWith [ Alert.tone Theme.Info, Alert.settings ctx.settings, Alert.id "dashboard-empty-day" ]
                    [ Html.text (Words.emptyDepotDay ctx.locale name ++ ". ")
                    , Link.view [ Link.settings ctx.settings ]
                        (Link.internal (Route.toPath (Route.Plan tiles.today (Just (depotOf model)))))
                        (Words.word ctx.locale "openPlan")
                    ]

            else
                Html.text ""

        _ ->
            Html.text ""


percent : Maybe Float -> List (Stat.Attribute msg)
percent rate =
    case rate of
        Just r ->
            [ Stat.decimal 1 (r * 100), Stat.unit "%" ]

        Nothing ->
            []


firstRow : Context -> Model -> List (Html Msg)
firstRow ctx model =
    let
        locale =
            ctx.locale

        tile id label extra =
            Stat.view
                [ Stat.label (Words.word locale label)
                , Stat.id id
                , Stat.settings ctx.settings
                , Stat.onRetry (Retry PTiles)
                , Stat.remote model.tiles extra
                ]
    in
    [ tile "tile-orders-due" "ordersDue" (\t -> [ Stat.int t.ordersDue ])
    , tile "tile-on-time" "onTimeToday" (onTimeAttributes locale)
    , tile "tile-routes-out" "routesOut" (\t -> [ Stat.int t.routesOut, Stat.caption (Words.routesOfTotal locale t.routes) ])
    , tile "tile-exceptions" "exceptionsPastDue" (\t -> [ Stat.int t.exceptionsPastDue ])
    , tile "tile-unplanned" "unplanned" (\t -> [ Stat.int t.unplannedTomorrow ])
    , tile "tile-workshop" "workshop" (\t -> [ Stat.int t.vehiclesInWorkshop ])
    ]


onTimeAttributes : Locale -> Tiles -> List (Stat.Attribute msg)
onTimeAttributes locale t =
    List.concat
        [ percent t.onTimeRate
        , [ Stat.caption (Words.stopsOfWindowed locale t.stopsOnTime t.stopsWindowed) ]
        , case ( t.onTimeRate, t.lastWeekRate ) of
            ( Just now, Just before ) ->
                [ Stat.deltaPoints ((now - before) * 100) ]

            _ ->
                []
        ]


secondRow : Context -> Model -> List (Html Msg)
secondRow ctx model =
    let
        locale =
            ctx.locale

        tile id label extra =
            Stat.view
                [ Stat.label (Words.word locale label)
                , Stat.id id
                , Stat.settings ctx.settings
                , Stat.onRetry (Retry PManager)
                , Stat.remote model.manager extra
                ]
    in
    [ tile "tile-week" "weekOnTime" <|
        \m ->
            List.concat
                [ percent m.weekRate
                , [ Stat.caption (Words.targetCaption locale m.targetPercent) ]
                , case m.weekRate of
                    Just r ->
                        [ Stat.deltaPoints (r * 100 - toFloat m.targetPercent), Stat.deltaLabel (Words.word locale "vsTarget") ]

                    Nothing ->
                        []
                ]
    , tile "tile-first-attempt" "firstAttempt" <|
        \m -> percent m.firstAttemptRate ++ [ Stat.caption (Words.firstAttemptStops locale m.firstAttemptStops) ]
    , tile "tile-cost" "costPerStop" <|
        \m ->
            case m.costPerStopMinor |> Maybe.andThen (Money.fromMinor Money.nok) of
                Just money ->
                    [ Stat.money money, Stat.caption (Words.costStops locale m.costStops) ]

                Nothing ->
                    []
    ]


chartCard : Context -> String -> Html Msg -> Html Msg
chartCard ctx title body =
    Card.view [ Card.title (Words.word ctx.locale title), Card.headingLevel 2 ] [ body ]


onTimeChart : Context -> Model -> Html Msg
onTimeChart ctx model =
    let
        locale =
            ctx.locale

        target =
            Remote.toMaybe model.onTime |> Maybe.map .targetPercent |> Maybe.withDefault 95

        data o =
            let
                points =
                    List.filterMap (\d -> Date.fromIso d.day |> Maybe.map (\date -> ( date, Maybe.map ((*) 100) d.rate ))) o.days
            in
            Chart.byDate (List.map Tuple.first points) [ Chart.seriesMaybe (Words.word locale "onTimeSeries") (List.map Tuple.second points) ]
    in
    Chart.lineRemote
        [ Chart.ariaLabel (Words.word locale "onTimeChart")
        , Chart.id "chart-on-time"
        , Chart.unit "%"
        , Chart.yMax 100
        , Chart.referenceLine (toFloat target) (Words.word locale "target")
        , Chart.emptyText (Words.word locale "noData")
        , Chart.onRetry (Retry POnTime)
        , Chart.settings ctx.settings
        ]
        (Remote.map data model.onTime)


statusChart : Context -> Model -> Html Msg
statusChart ctx model =
    Chart.donutRemote
        [ Chart.ariaLabel (Words.word ctx.locale "statusChart")
        , Chart.id "chart-status"
        , Chart.centerCaption (Words.word ctx.locale "orders")
        , Chart.emptyText (Words.word ctx.locale "noData")
        , Chart.onSelect SegmentPicked
        , Chart.onRetry (Retry PStatus)
        , Chart.settings ctx.settings
        ]
        (Remote.map (\s -> List.map (\c -> Chart.segment (Copy.status ctx.locale c.key) (toFloat c.count)) s.items) model.status)


hourlyChart : Context -> Model -> Html Msg
hourlyChart ctx model =
    let
        locale =
            ctx.locale

        label h =
            String.padLeft 2 '0' (String.fromInt h) ++ ":00"

        data hours =
            Chart.byCategory (List.map (.hour >> label) hours)
                [ Chart.series (Words.word locale "planned") (List.map (.planned >> toFloat) hours) |> Chart.asBars
                , Chart.series (Words.word locale "done") (List.map (.done >> toFloat) hours) |> Chart.asLine
                ]
    in
    Chart.comboRemote
        [ Chart.ariaLabel (Words.word locale "hourlyChart")
        , Chart.id "chart-hourly"
        , Chart.emptyText (Words.word locale "noData")
        , Chart.onRetry (Retry PHourly)
        , Chart.settings ctx.settings
        ]
        (Remote.map data model.hourly)


gauge : Context -> Model -> Html Msg
gauge ctx model =
    let
        locale =
            ctx.locale

        target =
            Remote.toMaybe model.tiles |> Maybe.map (.targetPercent >> toFloat) |> Maybe.withDefault 95
    in
    Chart.gaugeRemote
        [ Chart.ariaLabel (Words.word locale "gaugeChart")
        , Chart.id "chart-gauge"
        , Chart.range 0 100
        , Chart.unit "%"
        , Chart.centerCaption (Words.word locale "gaugeCaption")
        , Chart.emptyText (Words.word locale "gaugeEmpty")
        , Chart.thresholds
            [ { upTo = target - 5, label = Words.zoneLabel locale "low", tone = Theme.Danger }
            , { upTo = target, label = Words.zoneLabel locale "near", tone = Theme.Warning }
            , { upTo = 100, label = Words.zoneLabel locale "on", tone = Theme.Success }
            ]
        , Chart.onRetry (Retry PTiles)
        , Chart.settings ctx.settings
        ]
        (Remote.map (\t -> t.onTimeRate |> Maybe.map ((*) 100) |> Maybe.withDefault (0 / 0)) model.tiles)


atRiskList : Context -> Model -> Html Msg
atRiskList ctx model =
    let
        locale =
            ctx.locale

        row r =
            ( String.fromInt r.routeId
            , ListItem.view
                [ ListItem.href (Route.toPath (Route.RouteShow r.routeId))
                , ListItem.secondary (Words.atRiskLine locale r.riskStops r.minutesBehind)
                , ListItem.meta (r.depot ++ " - " ++ r.driver)
                , ListItem.icon Icon.warning
                ]
                r.code
            )
    in
    ListItem.viewRemote
        [ ListItem.ariaLabel (Words.word locale "atRisk")
        , ListItem.listId "dashboard-at-risk"
        , ListItem.onRetry (Retry PAtRisk)
        , ListItem.emptyState [ EmptyState.title (Words.word locale "atRiskEmpty"), EmptyState.icon Icon.check ]
        , ListItem.settings ctx.settings
        ]
        (Remote.map (List.map row) model.atRisk)
