module Page.Service exposing (Model, Msg, init, subscriptions, update, urlChanged, view)

{-| Screen 4: one service. Facts above, then the tabs Overview (the four golden signals under the one time
range), Dependencies, Deploys and History. The tab and the range are in the address (`?tab=deploys&range=7d`).
-}

import Api
import Api.Alerts as Alerts exposing (RuleRow)
import Api.Catalogue as Catalogue exposing (Dependency, Deploy, ServiceDetail)
import Api.Slos as Slos
import Api.Telemetry as Telemetry exposing (Query)
import Context exposing (Context, Out(..))
import Copy
import Copy.Alerts as AlertCopy
import Copy.Catalogue as Copy
import Copy.Observe as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Tag as Tag
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Page.ServiceSlos as ServiceSlos
import Route
import Time
import TimeRange exposing (Range)
import Ui
import Ui.RangeBar as RangeBar
import Ui.Rules as Rules
import Ui.Signals as Signals


type Tab
    = Overview
    | Dependencies
    | Deploys
    | Alerts
    | SloTab
    | History


type alias Model =
    { key : String
    , tabs : Tabs.State Tab
    , service : Remote ServiceDetail
    , deploys : ServerList.State Int Deploy
    , range : Range
    , bar : RangeBar.State
    , paused : Bool
    , gen : Int
    , signals : Dict String (Remote Query)
    , recent : List Deploy
    , rules : Remote (List RuleRow)
    , slos : Remote (List Slos.Slo)
    }


type Msg
    = TabsMsg (Tabs.Msg Tab)
    | GotService String (Result Api.Failure ServiceDetail)
    | Retry
    | DeploysMsg (ServerList.Msg Deploy)
    | GotDeploys String ServerList.Request (Result Api.Failure (ServerList.Answer Deploy))
    | RangeChanged Range
    | BarMsg RangeBar.Msg
    | PickPoint Int
    | TogglePause
    | Tick Time.Posix
    | GotSignal Int String (Result Api.Failure Query)
    | GotRecent Int (Result Api.Failure (List Deploy))
    | RetrySignals
    | GotRules String (Result Api.Failure (List RuleRow))
    | RetryRules
    | GotSlos String (Result Api.Failure (List Slos.Slo))
    | RetrySlos


tabName : Tab -> String
tabName tab =
    case tab of
        Overview ->
            "overview"

        Dependencies ->
            "dependencies"

        Deploys ->
            "deploys"

        Alerts ->
            "alerts"

        SloTab ->
            "slos"

        History ->
            "history"


{-| The tab the address names. A person who may not read alerts has no such tab and gets the first one.
-}
tabFromQuery : Context -> String -> Tab
tabFromQuery ctx query =
    if String.contains "tab=deploys" query then
        Deploys

    else if String.contains "tab=history" query then
        History

    else if String.contains "tab=alerts" query && ctx.can "alert.read" then
        Alerts

    else if String.contains "tab=slos" query then
        SloTab

    else if String.contains "tab=dependencies" query then
        Dependencies

    else
        Overview


signalMetrics : List String
signalMetrics =
    [ "requests", "error_rate", "latency_p95", "saturation" ]


init : Context -> String -> String -> ( Model, Cmd Msg, List Out )
init ctx key query =
    let
        step =
            ServerList.init ("deploys-" ++ key) []

        model =
            { key = key
            , tabs = Tabs.init "service-tabs" (tabFromQuery ctx query)
            , service = Remote.Loading
            , deploys = step.state
            , range = TimeRange.fromQuery query
            , bar = RangeBar.init
            , paused = False
            , gen = 0
            , signals = Dict.fromList (List.map (\m -> ( m, Remote.Loading )) signalMetrics)
            , recent = []
            , rules = Remote.Loading
            , slos = Remote.Loading
            }
    in
    ( model
    , Cmd.batch (loadService ctx key :: loadRules ctx key :: ServiceSlos.load ctx key (GotSlos key) :: fetchSignals ctx model :: Cmd.map DeploysMsg step.cmd :: List.map (fetchDeploys ctx key) step.requests)
    , []
    )


loadRules : Context -> String -> Cmd Msg
loadRules ctx key =
    if ctx.can "alert.read" then
        Api.get (Settings.locale ctx.settings)
            ("/alert-rules?pageSize=100&sort=name&dir=asc&service=" ++ key)
            (D.field "items" (D.list Alerts.ruleRowDecoder))
            (GotRules key)

    else
        -- no Alerts tab for this person (tabsView), so nothing to ask for
        Cmd.none


fetchSignals : Context -> Model -> Cmd Msg
fetchSignals ctx model =
    let
        span =
            TimeRange.bounds (Signals.nowOf ctx.settings) model.range

        l =
            Settings.locale ctx.settings

        ask metric =
            Telemetry.query l
                { metric = metric, services = [ model.key ], since = span.since, until = span.until, compare = model.range.compare }
                (GotSignal model.gen metric)
    in
    Cmd.batch
        (Api.get l
            ("/services/" ++ model.key ++ "/deploys?pageSize=200&sort=at&dir=desc")
            (D.field "items" (D.list Catalogue.deployDecoder))
            (GotRecent model.gen)
            :: List.map ask signalMetrics
        )


address : Model -> Tab -> String
address model tab =
    "/services/" ++ model.key ++ "?" ++ String.join "&" (("tab=" ++ tabName tab) :: List.map (\( n, v ) -> n ++ "=" ++ v) (TimeRange.toParams model.range))


subscriptions : Model -> Sub Msg
subscriptions model =
    case ( model.paused, TimeRange.refreshMillis model.range.refresh, Tabs.active model.tabs ) of
        ( False, Just ms, Overview ) ->
            Time.every ms Tick

        _ ->
            Sub.none


newRange : Context -> Range -> Model -> ( Model, Cmd Msg )
newRange ctx range model =
    let
        next =
            { model | range = range, gen = model.gen + 1, signals = Dict.map (\_ r -> Remote.refresh r) model.signals }
    in
    ( next, fetchSignals ctx next )


loadService : Context -> String -> Cmd Msg
loadService ctx key =
    Api.get (Settings.locale ctx.settings) ("/services/" ++ key) Catalogue.serviceDecoder (GotService key)


fetchDeploys : Context -> String -> ServerList.Request -> Cmd Msg
fetchDeploys ctx key request =
    Api.get (Settings.locale ctx.settings)
        (Api.listUrl ("/services/" ++ key ++ "/deploys") request)
        (Catalogue.answerDecoder Catalogue.deployDecoder)
        (GotDeploys key request)


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg )
urlChanged ctx query model =
    let
        tabbed =
            { model | tabs = Tabs.setActive (tabFromQuery ctx query) model.tabs }

        range =
            TimeRange.fromQuery query
    in
    if range == model.range then
        ( tabbed, Cmd.none )

    else
        newRange ctx range tabbed


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                changed =
                    Tabs.active tabs /= Tabs.active model.tabs
            in
            ( { model | tabs = tabs }
            , Cmd.map TabsMsg cmd
            , if changed then
                [ Replace (address model (Tabs.active tabs)) ]

              else
                []
            )

        RangeChanged range ->
            let
                ( next, cmd ) =
                    newRange ctx range model
            in
            ( next, cmd, [ Replace (address next (Tabs.active next.tabs)) ] )

        BarMsg inner ->
            let
                ( bar, barCmd, picked ) =
                    RangeBar.update ctx.settings model.range inner model.bar

                shown =
                    { model | bar = bar }
            in
            case picked of
                Just range ->
                    newRange ctx range shown |> (\( m, c ) -> ( m, Cmd.batch [ c, Cmd.map BarMsg barCmd ], [ Replace (address m (Tabs.active m.tabs)) ] ))

                Nothing ->
                    ( shown, Cmd.map BarMsg barCmd, [] )

        PickPoint index ->
            case Maybe.andThen (\centre -> TimeRange.narrow (Signals.nowOf ctx.settings) centre model.range) (Dict.get "requests" model.signals |> Maybe.andThen (\r -> Signals.pickedAt r index)) of
                Just range ->
                    newRange ctx range model |> (\( m, c ) -> ( m, c, [ Replace (address m (Tabs.active m.tabs)) ] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        TogglePause ->
            ( { model | paused = not model.paused }, Cmd.none, [] )

        Tick _ ->
            if model.paused || List.any Remote.isRefreshing (Dict.values model.signals) then
                ( model, Cmd.none, [] )

            else
                ( { model | signals = Dict.map (\_ r -> Remote.refresh r) model.signals }, fetchSignals ctx model, [] )

        GotRules key result ->
            if key /= model.key then
                ( model, Cmd.none, [] )

            else
                case Api.settle model.rules result of
                    ( remote, True ) ->
                        ( { model | rules = remote }, Cmd.none, [ SessionEnded ] )

                    ( remote, False ) ->
                        ( { model | rules = remote }, Cmd.none, [] )

        GotSlos key result ->
            if key /= model.key then
                ( model, Cmd.none, [] )

            else
                case Api.settle model.slos result of
                    ( remote, True ) ->
                        ( { model | slos = remote }, Cmd.none, [ SessionEnded ] )

                    ( remote, False ) ->
                        ( { model | slos = remote }, Cmd.none, [] )

        RetrySlos ->
            ( { model | slos = Remote.refresh model.slos }, ServiceSlos.load ctx model.key (GotSlos model.key), [] )

        RetryRules ->
            ( { model | rules = Remote.refresh model.rules }, loadRules ctx model.key, [] )

        RetrySignals ->
            ( { model | signals = Dict.map (\_ r -> Remote.refresh r) model.signals }, fetchSignals ctx model, [] )

        GotSignal gen metric result ->
            if gen /= model.gen then
                ( model, Cmd.none, [] )

            else
                case Api.settle (Dict.get metric model.signals |> Maybe.withDefault Remote.Loading) result of
                    ( remote, True ) ->
                        ( { model | signals = Dict.insert metric remote model.signals }, Cmd.none, [ SessionEnded ] )

                    ( remote, False ) ->
                        ( { model | signals = Dict.insert metric remote model.signals }, Cmd.none, [] )

        GotRecent gen result ->
            case result of
                Ok found ->
                    ( if gen == model.gen then
                        { model | recent = found }

                      else
                        model
                    , Cmd.none
                    , []
                    )

                Err _ ->
                    -- the bars are an extra: without them the latency line still draws
                    ( model, Cmd.none, [] )

        GotService key result ->
            if key /= model.key then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        ( { model | service = Remote.settle model.service (Ok detail) }, Cmd.none, [] )

                    Err failure ->
                        if Api.endsSession failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | service = Remote.settle model.service (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            ( { model | service = Remote.refresh model.service }, loadService ctx model.key, [] )

        DeploysMsg inner ->
            followDeploys ctx model (ServerList.update inner model.deploys)

        GotDeploys key request result ->
            if key /= model.key then
                ( model, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        if Api.endsSession failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            followDeploys ctx model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.deploys)

                    Ok answer ->
                        followDeploys ctx model (ServerList.update (ServerList.got request (Ok answer)) model.deploys)


followDeploys : Context -> Model -> ServerList.Step Int Deploy -> ( Model, Cmd Msg, List Out )
followDeploys ctx model step =
    ( { model | deploys = step.state }
    , Cmd.batch (Cmd.map DeploysMsg step.cmd :: List.map (fetchDeploys ctx model.key) step.requests)
    , []
    )


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        detail =
            Remote.toMaybe model.service

        title =
            case detail of
                Just d ->
                    d.row.name

                Nothing ->
                    model.key
    in
    { header =
        PageHeader.view
            ([ PageHeader.title title
             , PageHeader.backLink { href = Route.href Route.Services, label = Copy.breadcrumbServices l }
             ]
                ++ (case detail of
                        Just d ->
                            [ PageHeader.subtitle d.row.key
                            , PageHeader.badges [ Ui.statusBadge ctx.settings d.row.status, Ui.tierBadge ctx.settings d.row.tier ]
                            , PageHeader.actions (editAction ctx d)
                            ]

                        Nothing ->
                            []
                   )
            )
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "service", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.service
                (\d -> [ facts ctx d, tabsView ctx model d ])
            )
    , overlays = []
    }


{-| Edit, for a person with `service.edit`: open to an administrator and to a member of the owning team;
anyone else sees it disabled with the team that owns the service (the server answers 403 `notYourTeam`).
-}
editAction : Context -> ServiceDetail -> List (Html Msg)
editAction ctx d =
    let
        l =
            Settings.locale ctx.settings

        owns =
            ctx.user.role == "admin" || List.any (\t -> t.key == d.row.team.key) ctx.user.teams

        edit =
            Button.view
                [ Button.id "edit-service"
                , Button.href (Link.internal (Route.href (Route.ServiceEdit d.row.key)))
                , Button.disabled (not owns)
                , Button.settings ctx.settings
                ]
                (Copy.editService l)
    in
    if not (ctx.can "service.edit") then
        []

    else if owns then
        [ edit ]

    else
        [ Html.span [] [ Text.text (Copy.ownedBy l d.row.team.name) ], edit ]


facts : Context -> ServiceDetail -> Html Msg
facts ctx d =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view [ Card.title (Copy.factsAria l), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings ctx.settings ]
            ([ DescriptionList.text (Copy.teamLabel l) d.row.team.name
             , DescriptionList.text (Copy.kindColumn l) (Copy.kindName l d.row.kind)
             , DescriptionList.text (Copy.languageLabel l) d.row.language
             , DescriptionList.html (Copy.statusColumn l) (Ui.statusBadge ctx.settings d.row.status)
             , DescriptionList.text (Copy.statusSinceLabel l) (Ui.timeText ctx.settings d.row.statusSince)
             , DescriptionList.text (Copy.openIncidentsLabel l) (String.fromInt d.counts.openIncidents)
             , DescriptionList.text (Copy.hostsLabel l) (String.fromInt d.counts.hosts)
             , DescriptionList.text (Copy.repoLabel l) (orDash d.repo)
             , DescriptionList.text (Copy.runbookLabel l) (orDash d.runbookUrl)
             , DescriptionList.values (Copy.tagsLabel l) (List.map (\tag -> Tag.view [ Tag.settings ctx.settings ] tag) d.row.tags)
             ]
                ++ [ DescriptionList.fullWidth (DescriptionList.text (Copy.descriptionLabel l) (orDash d.description)) ]
            )
        ]


orDash : String -> String
orDash text =
    if String.isEmpty text then
        Copy.dash

    else
        text


tabsView : Context -> Model -> ServiceDetail -> Html Msg
tabsView ctx model d =
    let
        l =
            Settings.locale ctx.settings
    in
    Tabs.view TabsMsg
        [ Tabs.ariaLabel (Copy.tabsAria l)
        , Tabs.settings ctx.settings
        , Tabs.tabs
            (List.concat
                [ [ Tabs.tab Overview (Copy.overviewTab l)
                        |> Tabs.withPanel (\() -> signals ctx model)
                  , Tabs.tab Dependencies (Copy.dependenciesTab l)
                        |> Tabs.withCount (d.counts.dependencies + d.counts.dependents)
                        |> Tabs.withPanel (\() -> dependencies ctx d)
                  , Tabs.tab Deploys (Copy.deploysTab l)
                        |> Tabs.withCount d.counts.deploys
                        |> Tabs.withPanel (\() -> deploys ctx model)
                  ]
                , if ctx.can "alert.read" then
                    [ Tabs.tab Alerts (AlertCopy.alertsTab l)
                        |> Tabs.withPanel (\() -> alerts ctx model)
                    ]

                  else
                    []
                , [ Tabs.tab SloTab (ServiceSlos.tabName l)
                        |> Tabs.withPanel (\() -> ServiceSlos.view ctx RetrySlos model.slos)
                  , Tabs.tab History (Copy.historyTab l)
                        |> Tabs.withPanel (\() -> history ctx d)
                  ]
                ]
            )
        ]
        model.tabs


{-| The four golden signals under one range: traffic, errors, latency with the deploys as bars, saturation.
-}
signals : Context -> Model -> Html Msg
signals ctx model =
    let
        l =
            Settings.locale ctx.settings

        previous =
            Copy.previousSuffix l

        remote metric =
            Dict.get metric model.signals |> Maybe.withDefault Remote.NotAsked

        line metric title unit =
            Signals.lineView ctx.settings { id = "chart-" ++ metric, title = title, unit = unit, retry = RetrySignals, onPick = Just PickPoint } previous (remote metric)
    in
    Layout.stack [ Layout.gap 4 ]
        [ RangeBar.view ctx.settings { range = model.range, paused = model.paused, state = model.bar, onRange = RangeChanged, onPause = TogglePause, onBar = BarMsg }
        , if model.paused then
            Text.caption (Copy.pausedNote l)

          else
            Html.text ""
        , Layout.grid [ Layout.columns 2, Layout.minColumn 300, Layout.gap 4 ]
            [ line "requests" (Copy.signalRequests l) ""
            , line "error_rate" (Copy.signalErrorRate l) "%"
            , Signals.comboView ctx.settings
                { id = "chart-latency_p95", title = Copy.signalLatency l, unit = "ms", deploysLabel = Copy.deploysTab l, retry = RetrySignals, onPick = Just PickPoint }
                previous
                (remote "latency_p95")
                model.recent
            , line "saturation" (Copy.signalSaturation l) "%"
            ]
        ]


dependencies : Context -> ServiceDetail -> Html Msg
dependencies ctx d =
    let
        l =
            Settings.locale ctx.settings

        group heading items =
            Card.view [ Card.title heading, Card.headingLevel 2 ]
                [ if List.isEmpty items then
                    Text.muted (Copy.dependenciesEmpty l)

                  else
                    Layout.stack [ Layout.gap 2 ] (List.map (edge ctx) items)
                ]
    in
    Layout.grid [ Layout.columns 2, Layout.minColumn 300, Layout.gap 4 ]
        [ group (Copy.dependsOnHeading l) d.dependsOn
        , group (Copy.dependentsHeading l) d.dependents
        ]


edge : Context -> Dependency -> Html Msg
edge ctx dep =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
        ([ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Service dep.key))) dep.name
         , Ui.statusBadge ctx.settings dep.status
         , Text.caption (Copy.modeName l dep.mode)
         ]
            ++ (if dep.critical then
                    [ Badge.view [ Badge.tone Theme.Warning, Badge.settings ctx.settings ] (Copy.critical l) ]

                else
                    []
               )
        )


deploys : Context -> Model -> Html Msg
deploys ctx model =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    ServerList.viewTable DeploysMsg
        [ Table.columns
            [ Table.text (id "version") (Copy.versionColumn l) .versionTag [ Table.width 140 ]
            , Table.text (id "author") (Copy.authorColumn l) .authorName [ Table.width 160 ]
            , Table.text (id "at") (Copy.whenColumn l) (.at >> Ui.timeText ctx.settings) [ Table.width 190 ]
            , Table.badge (id "status")
                (Copy.statusColumn l)
                (\row ->
                    ( if row.status == "rolled_back" then
                        Theme.Warning

                      else
                        Theme.Success
                    , Copy.deployStatus l row.status
                    )
                )
                [ Table.width 130 ]
            , Table.text (id "note") (Copy.noteColumn l) .note [ Table.minWidth 200, Table.unsortable ]
            ]
        , Table.rowId Ids.int .id
        , Table.rowLabel .versionTag
        , Table.ariaLabel (Copy.deploysAria l)
        , Table.settings ctx.settings
        ]
        model.deploys


history : Context -> ServiceDetail -> Html Msg
history ctx d =
    let
        l =
            Settings.locale ctx.settings
    in
    Timeline.view
        [ Timeline.ariaLabel (Copy.historyAria l)
        , Timeline.emptyTitle (Copy.historyEmpty l)
        , Timeline.headingLevel 3
        , Timeline.settings ctx.settings
        ]
        (List.map
            (\note ->
                Timeline.event (String.fromInt note.id) note.at (Copy.actionLabel l note.action ++ ": " ++ note.summary)
                    |> Timeline.withAuthor note.userName
            )
            d.trail
        )


{-| The rules whose scope holds this service (the server answers `?service=`), with a link to silence it.
-}
alerts : Context -> Model -> Html Msg
alerts ctx model =
    let
        l =
            Settings.locale ctx.settings

        row r =
            Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
                [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.AlertRule r.id))) r.name
                , Badge.view [ Badge.tone (levelTone r.level), Badge.settings ctx.settings ] (AlertCopy.levelName l r.level)
                , Text.caption (Rules.describeCondition l r)
                , Badge.view [ Badge.tone (stateTone r), Badge.outline, Badge.settings ctx.settings ] (AlertCopy.firingText l r.firing r.pending)
                ]
    in
    Layout.stack [ Layout.gap 3 ]
        ((if ctx.can "alert.silence" then
            [ Button.view [ Button.id "silence-service", Button.href (Link.internal ("/silences?service=" ++ model.key)), Button.settings ctx.settings ] (AlertCopy.newSilence l) ]

          else
            []
         )
            ++ RemoteView.view [ RemoteView.id "service-rules", RemoteView.onRetry RetryRules, RemoteView.settings ctx.settings ]
                model.rules
                (\rules ->
                    if List.isEmpty rules then
                        [ Text.muted (AlertCopy.serviceAlertsEmpty l) ]

                    else
                        List.map row rules
                )
        )


levelTone : String -> Theme.Tone
levelTone level =
    case level of
        "critical" ->
            Theme.Danger

        "warning" ->
            Theme.Warning

        _ ->
            Theme.Info


stateTone : RuleRow -> Theme.Tone
stateTone r =
    if r.firing > 0 then
        Theme.Danger

    else if r.pending > 0 then
        Theme.Warning

    else
        Theme.Success
