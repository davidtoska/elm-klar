module Page.AlertRule exposing (Model, Msg, init, update, view)

{-| Screen 12: one alert rule. The sentence, the state per service, the metric against its threshold
(a dashed line), the recent events, the runbook, the rule as JSON and the history of changes with what
changed. The owning team edits it, and deletes it after a question. A rule that does not exist is a Not found state in the page, not a blank.
-}

import Api
import Api.Alerts as Alerts exposing (Event, RuleDetail)
import Api.Telemetry as Telemetry exposing (Query)
import Context exposing (Context, Out(..))
import Copy.Alerts as Copy
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.AuditLog as AuditLog
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.CodeBlock as CodeBlock
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Route
import Teams
import Time
import TimeRange
import Ui
import Ui.Rules as Rules
import Ui.Signals as Signals


type alias Model =
    { id : Int
    , rule : Remote RuleDetail
    , events : Remote (List Event)
    , metric : Remote Query
    , states : Table.State String
    , confirm : ConfirmDialog.State
    , keys : KlarApi.Keys
    }


type Msg
    = GotRule Int (Result Remote.Problem RuleDetail)
    | GotEvents Int (Result Remote.Problem (List Event))
    | GotMetric Int (Result Remote.Problem Query)
    | Retry
    | StatesMsg Table.Msg
    | AskDelete
    | ConfirmMsg ConfirmDialog.Msg
    | DeleteConfirmed
    | Deleted (KlarApi.Reply ())


init : Context -> Int -> ( Model, Cmd Msg, List Out )
init ctx id =
    ( { id = id, rule = Remote.Loading, events = Remote.Loading, metric = Remote.NotAsked, states = Table.init "rule-states", confirm = ConfirmDialog.init "rule-delete", keys = KlarApi.keys ctx.keySeed }
    , Cmd.batch [ loadRule ctx id, loadEvents ctx id ]
    , []
    )


loadRule : Context -> Int -> Cmd Msg
loadRule ctx id =
    Api.get (Settings.locale ctx.settings) ("/alert-rules/" ++ String.fromInt id) Alerts.ruleDetailDecoder (GotRule id)


loadEvents : Context -> Int -> Cmd Msg
loadEvents ctx id =
    Api.get (Settings.locale ctx.settings)
        ("/alert-rules/" ++ String.fromInt id ++ "/events?pageSize=20&sort=at&dir=desc")
        (D.field "items" (D.list Alerts.eventDecoder))
        (GotEvents id)


{-| The metric of the first condition with a number, for the service the server names: also a rule that has not been
evaluated yet has one in its scope. Without one there is nothing to draw, and no chart of all services in its place.
-}
loadMetric : Context -> RuleDetail -> Cmd Msg
loadMetric ctx detail =
    case ( Rules.firstThreshold detail.row.condition, detail.measured ) of
        ( _, "" ) ->
            Cmd.none

        ( Just ( metric, _ ), service ) ->
            let
                span =
                    TimeRange.bounds (Signals.nowOf ctx.settings) (TimeRange.fromQuery "range=6h")
            in
            Telemetry.query (Settings.locale ctx.settings)
                { metric = metric
                , services = [ service ]
                , since = span.since
                , until = span.until
                , compare = TimeRange.NoCompare
                }
                (GotMetric detail.row.id)

        ( Nothing, _ ) ->
            Cmd.none


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotRule id result ->
            if id /= model.id then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        ( { model | rule = Remote.settle model.rule (Ok detail), metric = onlyIf (detail.measured /= "") Remote.Loading |> List.head |> Maybe.withDefault Remote.NotAsked }, loadMetric ctx detail, [] )

                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | rule = Remote.settle model.rule (Err failure) }, Cmd.none, [] )

        GotEvents id result ->
            if id /= model.id then
                ( model, Cmd.none, [] )

            else
                case Api.settle model.events result of
                    ( remote, ended ) ->
                        ( { model | events = remote }, Cmd.none, onlyIf ended SessionEnded )

        GotMetric id result ->
            if id /= model.id then
                ( model, Cmd.none, [] )

            else
                case Api.settle model.metric result of
                    ( remote, ended ) ->
                        ( { model | metric = remote }, Cmd.none, onlyIf ended SessionEnded )

        Retry ->
            ( { model | rule = Remote.refresh model.rule, events = Remote.refresh model.events }
            , Cmd.batch [ loadRule ctx model.id, loadEvents ctx model.id ]
            , []
            )

        StatesMsg inner ->
            let
                ( states, cmd ) =
                    Table.update inner model.states
            in
            ( { model | states = states }, Cmd.map StatesMsg cmd, [] )

        AskDelete ->
            ConfirmDialog.open "rule-delete-open" model.confirm |> (\( confirm, cmd ) -> ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] ))

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm |> (\( confirm, cmd ) -> ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] ))

        DeleteConfirmed ->
            let
                ( keys, cmd ) =
                    Alerts.deleteRule (Settings.locale ctx.settings) model.id Deleted model.keys
            in
            ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }, cmd, [] )

        Deleted reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> deleted ctx result { model | keys = keys })


deleted : Context -> Result Remote.Problem () -> Model -> ( Model, Cmd Msg, List Out )
deleted ctx result model =
    case result of
        Ok () ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.confirm
            in
            ( { model | confirm = confirm }
            , Cmd.map ConfirmMsg cmd
            , [ Notify Theme.Success (Copy.ruleDeleted (Settings.locale ctx.settings) (nameOf ctx model)), Go Route.AlertRules ]
            )

        Err failure ->
            ( { model | confirm = ConfirmDialog.setFailed failure model.confirm }, Cmd.none, Teams.ended failure )


nameOf : Context -> Model -> String
nameOf ctx model =
    Remote.toMaybe model.rule |> Maybe.map (.row >> .name) |> Maybe.withDefault (Copy.navRules (Settings.locale ctx.settings))


onlyIf : Bool -> a -> List a
onlyIf yes value =
    if yes then
        [ value ]

    else
        []


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            ([ PageHeader.title (nameOf ctx model)
             , PageHeader.backLink { href = Route.href Route.AlertRules, label = Copy.backToRules l }
             ]
                ++ (case Remote.toMaybe model.rule of
                        Just d ->
                            [ PageHeader.badges
                                [ Badge.view [ Badge.tone (levelTone d.row.level), Badge.settings ctx.settings ] (Copy.levelName l d.row.level)
                                , Badge.view
                                    [ Badge.tone
                                        (if d.row.enabled then
                                            Theme.Success

                                         else
                                            Theme.Neutral
                                        )
                                    , Badge.outline
                                    , Badge.settings ctx.settings
                                    ]
                                    (if d.row.enabled then
                                        Copy.enabledColumn l

                                     else
                                        Copy.offBadge l
                                    )
                                ]
                            ]
                                ++ (if ctx.can "alert.edit" then
                                        [ PageHeader.actions
                                            (Button.view [ Button.id "duplicate-rule", Button.href (Link.internal (Route.href Route.AlertRuleNew ++ "?from=" ++ String.fromInt d.row.id)), Button.settings ctx.settings ] (Copy.duplicateRule l)
                                                :: Teams.ownedActions ctx
                                                    d.row.team
                                                    (\owned ->
                                                        [ Button.view [ Button.danger, Button.id "rule-delete-open", Button.disabled (not owned), Button.onClick AskDelete, Button.settings ctx.settings ] (Copy.deleteRule l)
                                                        , Button.view [ Button.primary, Button.id "edit-rule", Button.disabled (not owned), Button.href (Link.internal (Route.href (Route.AlertRuleEdit d.row.id))), Button.settings ctx.settings ] (Copy.editRule l)
                                                        ]
                                                    )
                                            )
                                        ]

                                    else
                                        []
                                   )

                        Nothing ->
                            []
                   )
            )
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "alert-rule", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.rule
                (\d -> sections ctx model d)
            )
    , overlays =
        [ ConfirmDialog.view ConfirmMsg
            [ ConfirmDialog.message (Copy.deleteRuleBody l)
            , ConfirmDialog.confirmLabel (Copy.deleteRule l)
            , ConfirmDialog.cancelLabel (Copy.cancel l)
            , ConfirmDialog.tone Theme.Danger
            , ConfirmDialog.onConfirm DeleteConfirmed
            , ConfirmDialog.settings ctx.settings
            ]
            model.confirm
            (Copy.deleteRuleTitle l (nameOf ctx model))
        ]
    }


levelTone : String -> Theme.Tone
levelTone level =
    case level of
        "critical" ->
            Theme.Danger

        "warning" ->
            Theme.Warning

        _ ->
            Theme.Info


sections : Context -> Model -> RuleDetail -> List (Html Msg)
sections ctx model d =
    let
        l =
            Settings.locale ctx.settings
    in
    [ Card.view [ Card.title (Rules.describeCondition l d.row), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings ctx.settings ]
            [ DescriptionList.text (Copy.appliesColumn l) (Rules.describeScope l ctx d.row.scope)
            , DescriptionList.text (Copy.teamColumn l) d.row.team.name
            , DescriptionList.text (Copy.filterAction l) (Copy.actionName l d.row.action)
            , DescriptionList.text (Copy.servicesColumn l) (String.fromInt d.row.services)
            , DescriptionList.text (Copy.whoColumn l) d.row.createdBy
            , DescriptionList.text (Copy.stateColumn l) (Copy.firingText l d.row.firing d.row.pending)
            ]
        ]
    , metricCard ctx model d
    , Card.view [ Card.title (Copy.statesHeading l), Card.headingLevel 2 ]
        [ Table.view StatesMsg
            [ Table.columns
                [ Table.custom (Table.columnId "service")
                    (Copy.servicesColumn l)
                    (\s -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Service s.serviceKey))) s.serviceName)
                    [ Table.minWidth 180, Table.sortText .serviceName ]
                , Table.badge (Table.columnId "state")
                    (Copy.stateColumn l)
                    (\s -> ( stateTone s.state, Copy.stateName l s.state ))
                    [ Table.width 140 ]
                , Table.text (Table.columnId "since") (Copy.sinceColumn l) (.since >> Ui.timeText ctx.settings) [ Table.width 200 ]
                ]
            , Table.remote (Remote.Loaded d.states)
            , Table.rowId Ids.string .serviceKey
            , Table.rowLabel .serviceName
            , Table.ariaLabel (Copy.statesHeading l)
            , Table.settings ctx.settings
            ]
            model.states
        ]
    , Card.view [ Card.title (Copy.eventsHeading l), Card.headingLevel 2 ]
        [ eventsView ctx model ]
    , Card.view [ Card.title (Copy.runbookHeading l), Card.headingLevel 2 ]
        [ if String.isEmpty d.row.runbookMd then
            Text.muted (Copy.noRunbook l)

          else
            Markdown.view [ Markdown.headingOffset 2, Markdown.settings ctx.settings ] d.row.runbookMd
        ]
    , Card.view [ Card.title (Copy.jsonHeading l), Card.headingLevel 2 ]
        [ CodeBlock.view [ CodeBlock.language CodeBlock.json, CodeBlock.maxHeight 280, CodeBlock.settings ctx.settings ]
            { id = "rule-json", label = Copy.jsonHeading l, source = E.encode 2 (Rule.encode d.row.condition) }
        ]
    , Card.view [ Card.title (Copy.historyHeading l), Card.headingLevel 2 ]
        [ AuditLog.view [ AuditLog.id "rule-history", AuditLog.settings ctx.settings ]
            { label = Copy.historyHeading l
            , ids = Ids.int
            , entries = Remote.Loaded (List.map (historyEntry l) d.trail)
            }
        ]
    ]


stateTone : String -> Theme.Tone
stateTone state =
    case state of
        "firing" ->
            Theme.Danger

        "pending" ->
            Theme.Warning

        "silenced" ->
            Theme.Info

        _ ->
            Theme.Success


historyEntry : Locale -> { a | id : Int, at : Time.Posix, userName : String, summary : String, changes : List { field : String, from : String, to : String } } -> AuditLog.Entry Int
historyEntry _ note =
    AuditLog.entry { id = note.id, actor = note.userName, action = note.summary, at = note.at }
        |> (if List.isEmpty note.changes then
                identity

            else
                AuditLog.withDiff
                    (Diff.fields (List.map (\c -> { label = c.field, before = Just c.from, after = Just c.to }) note.changes))
           )


metricCard : Context -> Model -> RuleDetail -> Html Msg
metricCard ctx model d =
    let
        l =
            Settings.locale ctx.settings

        threshold =
            Rules.firstThreshold d.row.condition
    in
    case threshold of
        Nothing ->
            Html.text ""

        Just ( metric, value ) ->
            Card.view [ Card.title (Copy.metricHeading l metric), Card.headingLevel 2 ]
                [ Chart.lineRemote
                    [ Chart.id "rule-metric"
                    , Chart.title (Copy.metricHeading l metric)
                    , Chart.ariaLabel (Copy.metricAria l)
                    , Chart.height 220
                    , Chart.onRetry Retry
                    , Chart.settings ctx.settings
                    ]
                    (Remote.map
                        (\q ->
                            Chart.byTime q.times
                                (List.map (\s -> Chart.seriesMaybe s.name s.values) q.series
                                    ++ [ Chart.series (Copy.thresholdName l) (List.map (\_ -> value) q.times) |> Chart.dashed ]
                                )
                        )
                        model.metric
                    )
                ]


eventsView : Context -> Model -> Html Msg
eventsView ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Timeline.viewRemote
        [ Timeline.ariaLabel (Copy.eventsHeading l)
        , Timeline.emptyTitle (Copy.eventsEmpty l)
        , Timeline.headingLevel 3
        , Timeline.settings ctx.settings
        ]
        (Remote.map
            (List.map
                (\e ->
                    Timeline.event (String.fromInt e.id) e.at (e.serviceName ++ ": " ++ Copy.stateName l e.from ++ " " ++ Copy.windowTo l ++ " " ++ Copy.stateName l e.to)
                        |> Timeline.withTone (stateTone e.to)
                )
            )
            model.events
        )
