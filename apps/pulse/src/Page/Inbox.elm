module Page.Inbox exposing (Action(..), Model, Msg(..), init, reload, shortcuts, subscriptions, update, view)

{-| Screen 10, `/alerts`: what needs somebody now, one at a time. A row is an open incident with its paging alerts, or
a firing alert that pages nobody. `e` acknowledges the chosen row and moves to the next, Shift+E takes every alert of
the service, `s` silences the rule there for an hour, `d` declares an incident, `o` or Enter opens. The list is read
again every 30 seconds; an acknowledged alert can be taken back from its toast.
-}

import Api
import Api.Alerts as Alerts exposing (RuleDetail)
import Api.Inbox as Inbox exposing (Row)
import Api.Telemetry as Telemetry exposing (Query)
import Context exposing (Context, Out(..))
import Copy.Alerts as AlertCopy
import Copy.Inbox as Copy
import Copy.Incidents as Incidents
import Html exposing (Html)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Klar.SplitButton as SplitButton
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.WorkQueue as WorkQueue
import Page.Inbox.Detail as Detail
import Page.Incident.Cards as Cards
import Route
import Time
import TimeRange
import Ui
import Ui.Rules as Rules
import Ui.Signals as Signals
import Url


type alias Model =
    { rows : Remote (List Row)
    , queue : WorkQueue.State
    , split : SplitButton.State
    , detail : Maybe Detail
    , busy : Bool
    , keys : KlarApi.Keys
    }


{-| What the pane reads for the chosen alert: its rule, and the rule's metric over the last 30 minutes.
-}
type alias Detail =
    { key : String, rule : Remote RuleDetail, metric : Remote Query }


type Action
    = Ack
    | AckService
    | AckRule
    | Silence
    | Declare
    | Open


type Msg
    = GotRows (Result Remote.Problem (List Row))
    | Reload
    | Tick Time.Posix
    | QueueMsg WorkQueue.Msg
    | SplitMsg SplitButton.Msg
    | GotRule String (Result Remote.Problem RuleDetail)
    | GotMetric String (Result Remote.Problem Query)
    | RetryDetail
    | Do Action
    | OpenRow String
    | Acked Row (KlarApi.Reply (List Int))
    | Silenced Row (KlarApi.Reply Alerts.Silence)


init : Context -> ( Model, Cmd Msg, List Out )
init ctx =
    ( { rows = Remote.Loading
      , queue = WorkQueue.init "alert-inbox"
      , split = SplitButton.init "inbox-ack"
      , detail = Nothing
      , busy = False
      , keys = KlarApi.keys ctx.keySeed
      }
    , Inbox.get (Settings.locale ctx.settings) GotRows
    , []
    )


reload : Context -> Model -> ( Model, Cmd Msg, List Out )
reload ctx model =
    ( { model | rows = Remote.refresh model.rows }, Inbox.get (Settings.locale ctx.settings) GotRows, [] )


subscriptions : Sub Msg
subscriptions =
    Time.every 30000 Tick


chosen : Model -> Maybe Row
chosen model =
    let
        key =
            WorkQueue.selected Ids.string model.queue
    in
    Remote.withDefault [] model.rows |> List.filter (\r -> Just r.key == key) |> List.head


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        GotRows result ->
            case Api.settle model.rows result of
                ( rows, ended ) ->
                    let
                        settled =
                            { model | rows = rows }
                    in
                    ( settled, Cmd.none, onlyIf ended SessionEnded )
                        |> (if WorkQueue.selected Ids.string model.queue == Nothing then
                                andSelect ctx (Remote.withDefault [] rows |> List.head |> Maybe.map .key)

                            else
                                identity
                           )

        Reload ->
            reload ctx model

        Tick _ ->
            reload ctx model

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue
            in
            ( { model | queue = queue }, Cmd.map QueueMsg cmd, [] ) |> andSelect ctx (WorkQueue.selected Ids.string queue)

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    SplitButton.update inner model.split
            in
            ( { model | split = split }, Cmd.map SplitMsg cmd, [] )

        GotRule key result ->
            withDetail key
                model
                (\detail ->
                    case Api.settle detail.rule result of
                        ( rule, ended ) ->
                            ( { model | detail = Just { detail | rule = rule, metric = Remote.Loading } }
                            , Remote.toMaybe rule |> Maybe.map2 (loadMetric ctx) (chosen model) |> Maybe.withDefault Cmd.none
                            , onlyIf ended SessionEnded
                            )
                )

        GotMetric key result ->
            withDetail key
                model
                (\detail ->
                    case Api.settle detail.metric result of
                        ( metric, ended ) ->
                            ( { model | detail = Just { detail | metric = metric } }, Cmd.none, onlyIf ended SessionEnded )
                )

        RetryDetail ->
            ( { model | detail = Nothing }, Cmd.none, [] ) |> andSelect ctx (Maybe.map .key (chosen model))

        OpenRow key ->
            case List.filter (\r -> r.key == key) (Remote.withDefault [] model.rows) of
                row :: _ ->
                    ( model, Cmd.none, open row )

                [] ->
                    ( model, Cmd.none, [] )

        Do action ->
            case chosen model of
                Just row ->
                    if model.busy || not (List.member action (List.map .action (actionsOf ctx row))) then
                        ( model, Cmd.none, [] )

                    else
                        act ctx action row model

                Nothing ->
                    ( model, Cmd.none, [] )

        Acked row reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> acked ctx l row result { model | keys = keys })

        Silenced row reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> silenced ctx l row result { model | keys = keys })


silenced : Context -> Locale -> Row -> Result Remote.Problem Alerts.Silence -> Model -> ( Model, Cmd Msg, List Out )
silenced ctx l row result model =
    case result of
        Ok _ ->
            let
                ( next, cmd, outs ) =
                    leave ctx row (\r -> r.ruleId == row.ruleId && r.ruleId /= Nothing && r.serviceKey == row.serviceKey) identity model
            in
            ( next, cmd, outs ++ [ Notify Theme.Success (Copy.silenced l row.serviceName) ] )

        Err failure ->
            refused ctx failure model


acked : Context -> Locale -> Row -> Result Remote.Problem (List Int) -> Model -> ( Model, Cmd Msg, List Out )
acked ctx l row result model =
    case result of
        Ok ids ->
            let
                gone r =
                    case r.eventId of
                        Just id ->
                            List.member id ids

                        Nothing ->
                            False

                taken r =
                    if r.key == row.key then
                        { r | needsAck = False }

                    else
                        r

                what =
                    case row.incident of
                        Just i ->
                            Incidents.label i.number

                        Nothing ->
                            row.title ++ ", " ++ row.serviceName

                ( next, cmd, outs ) =
                    leave ctx row gone taken model
            in
            ( next
            , cmd
            , outs
                ++ [ if List.isEmpty ids then
                        Notify Theme.Success (Copy.acked l 1 what)

                     else
                        Undoable (Copy.acked l (List.length ids) what)
                            { path = "/alerts/unack"
                            , body = E.object [ ( "eventIds", E.list E.int ids ) ]
                            }
                   , PagesChanged
                   ]
            )

        Err failure ->
            refused ctx failure model


{-| Somebody else may have been first: say so, and read the list again.
-}
refused : Context -> Remote.Problem -> Model -> ( Model, Cmd Msg, List Out )
refused ctx failure model =
    let
        ( next, cmd, _ ) =
            reload ctx { model | busy = False }
    in
    ( next
    , cmd
    , if KlarApi.sessionEnded failure then
        [ SessionEnded ]

      else
        [ Notify Theme.Danger (Api.explain (Settings.locale ctx.settings) failure) ]
    )


act : Context -> Action -> Row -> Model -> ( Model, Cmd Msg, List Out )
act ctx action row model =
    let
        l =
            Settings.locale ctx.settings

        send write =
            let
                ( keys, cmd ) =
                    write model.keys
            in
            ( { model | busy = True, keys = keys }, cmd, [] )

        events which =
            Remote.withDefault [] model.rows |> List.filter which |> List.filterMap .eventId
    in
    case ( action, row.incident ) of
        ( Ack, Just incident ) ->
            send (Inbox.ackIncident l incident (Acked row))

        ( Ack, Nothing ) ->
            send (Inbox.ackAlert l (Maybe.withDefault 0 row.eventId) (Acked row))

        ( AckService, _ ) ->
            send (Inbox.ackMany l ( "serviceKey", E.string row.serviceKey ) (events (\r -> r.serviceKey == row.serviceKey)) (Acked row))

        ( AckRule, _ ) ->
            send (Inbox.ackMany l ( "ruleId", E.int (Maybe.withDefault 0 row.ruleId) ) (events (\r -> r.ruleId == row.ruleId)) (Acked row))

        ( Silence, _ ) ->
            send
                (Alerts.silenceFor l
                    { name = Copy.silenceName l row.title row.serviceName
                    , scope = Rule.allOf [ Rule.is "service" row.serviceKey ]
                    , ruleId = row.ruleId
                    , minutes = 60
                    , event = Maybe.withDefault 0 row.eventId
                    }
                    (Silenced row)
                )

        ( Declare, _ ) ->
            ( model
            , Cmd.none
            , [ Visit
                    (Route.href Route.IncidentNew
                        ++ "?service="
                        ++ Url.percentEncode row.serviceKey
                        ++ "&title="
                        ++ Url.percentEncode (Copy.declareTitle row.title row.serviceName)
                    )
              ]
            )

        ( Open, _ ) ->
            ( model, Cmd.none, open row )


open : Row -> List Out
open row =
    case ( row.incident, row.ruleId ) of
        ( Just incident, _ ) ->
            [ Go (Route.Incident incident.number) ]

        ( Nothing, Just rule ) ->
            [ Go (Route.AlertRule rule) ]

        _ ->
            []


{-| A row was handled: take away what is gone, choose the next one and read the list again. The button or row that had
the focus may be gone too, so the focus goes to the next row.
-}
leave : Context -> Row -> (Row -> Bool) -> (Row -> Row) -> Model -> ( Model, Cmd Msg, List Out )
leave ctx row gone taken model =
    let
        rows =
            Remote.withDefault [] model.rows

        kept =
            List.filter (gone >> not) rows |> List.map taken

        after =
            dropTo row.key rows |> List.filter (gone >> not) |> List.head

        next =
            case after of
                Just r ->
                    Just r.key

                Nothing ->
                    List.reverse kept |> List.head |> Maybe.map .key
    in
    ( { model | busy = False, rows = Remote.map (\_ -> kept) model.rows |> Remote.refresh }
    , Inbox.get (Settings.locale ctx.settings) GotRows
    , []
    )
        |> andSelect ctx next
        |> focusChosen


focusChosen : ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg, List Out )
focusChosen ( model, cmd, outs ) =
    ( model, Cmd.batch [ cmd, Cmd.map QueueMsg (WorkQueue.focusSelected model.queue) ], outs )


dropTo : String -> List Row -> List Row
dropTo key rows =
    case rows of
        [] ->
            []

        r :: rest ->
            if r.key == key then
                rest

            else
                dropTo key rest


{-| Chooses a row and reads what its pane needs, unless it is the one that is shown.
-}
andSelect : Context -> Maybe String -> ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg, List Out )
andSelect ctx key ( model, cmd, outs ) =
    let
        next =
            { model | queue = WorkQueue.setSelected Ids.string key model.queue }
    in
    if key == Maybe.map .key model.detail then
        ( next, cmd, outs )

    else
        case chosen next of
            Just row ->
                ( { next | detail = Just { key = row.key, rule = Remote.Loading, metric = Remote.NotAsked } }
                , Cmd.batch
                    [ cmd
                    , case ( row.incident, row.ruleId ) of
                        ( Nothing, Just rule ) ->
                            Api.get (Settings.locale ctx.settings) ("/alert-rules/" ++ String.fromInt rule) Alerts.ruleDetailDecoder (GotRule row.key)

                        _ ->
                            Cmd.none
                    ]
                , outs
                )

            Nothing ->
                ( { next | detail = Nothing }, cmd, outs )


loadMetric : Context -> Row -> RuleDetail -> Cmd Msg
loadMetric ctx row rule =
    case Rules.firstThreshold rule.row.condition of
        Just ( metric, _ ) ->
            let
                now =
                    Time.posixToMillis (Signals.nowOf ctx.settings)
            in
            Telemetry.query (Settings.locale ctx.settings)
                { metric = metric, services = [ row.serviceKey ], since = now - 1800000, until = now, compare = TimeRange.NoCompare }
                (GotMetric row.key)

        Nothing ->
            Cmd.none


withDetail : String -> Model -> (Detail -> ( Model, Cmd Msg, List Out )) -> ( Model, Cmd Msg, List Out )
withDetail key model fn =
    case model.detail of
        Just detail ->
            if detail.key == key then
                fn detail

            else
                ( model, Cmd.none, [] )

        Nothing ->
            ( model, Cmd.none, [] )


onlyIf : Bool -> a -> List a
onlyIf yes value =
    if yes then
        [ value ]

    else
        []



-- KEYS


{-| What this person may do with the row. The keys, the buttons and the messages all go through this list.
-}
actionsOf : Context -> Row -> List { action : Action, keys : Shortcut.Keys }
actionsOf ctx row =
    let
        when yes action keys =
            onlyIf yes { action = action, keys = keys }

        alone =
            row.incident == Nothing
    in
    List.concat
        [ when (row.needsAck && ctx.can (ackNeeds row)) Ack (Shortcut.char 'e')
        , when (alone && row.action /= "page" && ctx.can "alert.ack") AckService (Shortcut.shift (Shortcut.char 'e'))
        , when (alone && row.action /= "page" && ctx.can "alert.ack") AckRule (Shortcut.shift (Shortcut.char 'r'))
        , when (alone && ctx.can "alert.silence") Silence (Shortcut.char 's')
        , when (alone && ctx.can "incident.declare") Declare (Shortcut.char 'd')
        , when True Open (Shortcut.char 'o')
        ]


ackNeeds : Row -> String
ackNeeds row =
    if row.incident == Nothing then
        "alert.ack"

    else
        "incident.respond"


{-| Every key of the page, whichever row is chosen, so the help lists them all.
-}
shortcuts : Context -> (Msg -> msg) -> List (Shortcut msg)
shortcuts ctx wrap =
    let
        l =
            Settings.locale ctx.settings

        key permission keys label action =
            onlyIf (ctx.can permission) (Shortcut.shortcut keys (Copy.group l) label (wrap (Do action)))
    in
    List.concat
        [ key "alert.ack" (Shortcut.char 'e') (Copy.ack l) Ack
        , key "alert.ack" (Shortcut.shift (Shortcut.char 'e')) (Copy.ackService l Nothing) AckService
        , key "alert.ack" (Shortcut.shift (Shortcut.char 'r')) (Copy.ackRule l) AckRule
        , key "alert.silence" (Shortcut.char 's') (Copy.silence l) Silence
        , key "incident.declare" (Shortcut.char 'd') (Copy.declare l) Declare
        , key "alert.read" (Shortcut.char 'o') (Copy.openIncident l ++ " / " ++ Copy.openRule l) Open
        ]



-- VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header = PageHeader.view [ PageHeader.title (Route.title l Route.Inbox), PageHeader.subtitle (Copy.subtitle l) ]
    , body =
        if Remote.toMaybe model.rows == Just [] then
            EmptyState.view
                [ EmptyState.settings ctx.settings
                , EmptyState.icon Icon.checkCircle
                , EmptyState.title (Copy.emptyTitle l)
                , EmptyState.description (Copy.emptyHint l)
                , EmptyState.actions [ Button.view [ Button.href (Link.internal (Route.href Route.AlertRules)), Button.settings ctx.settings ] (Copy.allClear l) ]
                ]

        else
            WorkQueue.view QueueMsg
                [ WorkQueue.meta
                    (\r ->
                        [ { text = levelText l r, tone = Just (levelTone r) }
                        , { text = Ui.timeText ctx.settings r.at, tone = Nothing }
                        ]
                            ++ (case r.incident |> Maybe.andThen .ackedBy of
                                    -- who acknowledged it, which is not who commands it
                                    Just name ->
                                        [ { text = Copy.heldBy l name, tone = Nothing } ]

                                    Nothing ->
                                        []
                               )
                    )
                , WorkQueue.onKey [ { keys = Shortcut.enter, label = Copy.open l, onPress = OpenRow } ]
                , WorkQueue.searchable
                , WorkQueue.onRetry Reload
                , WorkQueue.settings ctx.settings
                ]
                { label = Copy.label l
                , items = model.rows
                , ids = Ids.string
                , id = .key
                , title = titleOf
                , summary = summaryOf l
                , detail = detailView ctx model
                }
                model.queue
    , overlays = []
    }


titleOf : Row -> String
titleOf row =
    case row.incident of
        Just i ->
            Incidents.label i.number ++ ": " ++ row.title

        Nothing ->
            row.title


summaryOf : Locale -> Row -> String
summaryOf l row =
    case row.incident of
        Just _ ->
            row.serviceName ++ " · " ++ Copy.alertCount l (List.length row.alerts)

        Nothing ->
            row.serviceName


levelText : Locale -> Row -> String
levelText l row =
    case row.incident of
        Just i ->
            Incidents.severityName l i.severity
                ++ (if row.needsAck then
                        ""

                    else
                        ", " ++ String.toLower (Incidents.statusName l i.status)
                   )

        Nothing ->
            AlertCopy.levelName l row.level


levelTone : Row -> Theme.Tone
levelTone row =
    case ( row.needsAck, row.incident, row.level ) of
        ( False, _, _ ) ->
            Theme.Neutral

        ( True, Just incident, _ ) ->
            -- a severity has one color on every screen
            Cards.tone incident.severity

        ( True, Nothing, "critical" ) ->
            Theme.Danger

        ( True, Nothing, "warning" ) ->
            Theme.Warning

        _ ->
            Theme.Info


detailView : Context -> Model -> Row -> Html Msg
detailView ctx model row =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        (Layout.row [ Layout.gap 2, Layout.wrap ]
            [ Badge.view [ Badge.tone (levelTone row), Badge.settings ctx.settings ] (levelText l row)
            , Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Service row.serviceKey))) row.serviceName
            , Text.muted (Ui.timeText ctx.settings row.at)
            ]
            :: buttons ctx model row
            :: (case row.incident of
                    Just incident ->
                        Detail.incident ctx row incident

                    Nothing ->
                        Detail.alert ctx RetryDetail row (Maybe.map .rule model.detail |> Maybe.withDefault Remote.NotAsked) (Maybe.map .metric model.detail |> Maybe.withDefault Remote.NotAsked)
               )
        )


buttons : Context -> Model -> Row -> Html Msg
buttons ctx model row =
    let
        l =
            Settings.locale ctx.settings

        allowed =
            actionsOf ctx row

        ifAllowed action html =
            onlyIf (List.any (\a -> a.action == action) allowed) html

        button id text action more =
            ifAllowed action
                (Button.view
                    ([ Button.id id, Button.onClick (Do action), Button.settings ctx.settings ] ++ more)
                    text
                )
    in
    Layout.row [ Layout.gap 2, Layout.wrap ]
        (List.concat
            [ if List.any (\a -> a.action == AckService) allowed then
                [ SplitButton.view SplitMsg
                    [ SplitButton.primary, SplitButton.loading model.busy, SplitButton.menuLabel (Copy.moreActions l), SplitButton.settings ctx.settings ]
                    { label = Copy.ack l
                    , onClick = Do Ack
                    , items =
                        [ Menu.item (Copy.ackService l (Just ( row.sameService, row.serviceName ))) (Do AckService) |> Menu.withShortcut (Shortcut.shift (Shortcut.char 'e'))
                        , Menu.item (Copy.ackRule l) (Do AckRule) |> Menu.withShortcut (Shortcut.shift (Shortcut.char 'r'))
                        ]
                    }
                    model.split
                ]

              else
                button "inbox-ack-one" (Copy.ack l) Ack [ Button.primary, Button.loading model.busy ]
            , button "inbox-silence" (Copy.silence l) Silence []
            , button "inbox-declare" (Copy.declare l) Declare []
            , button "inbox-open"
                (if row.incident == Nothing then
                    Copy.openRule l

                 else
                    Copy.openIncident l
                )
                Open
                []
            ]
        )
