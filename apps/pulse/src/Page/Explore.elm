module Page.Explore exposing (Model, Msg, init, subscriptions, update, urlChanged, view)

{-| Screen 27, `/explore`: one metric over the services a filter names, in groups, drawn as the person likes. The address
holds the whole query and the range, so it can be sent to someone. "Save to dashboard" makes a panel of it; opened from
a panel (`dashboard` and `panel` in the address) it changes that panel instead.
-}

import Api
import Api.Catalogue as Catalogue exposing (ServiceRow)
import Api.Dashboards as Dashboards exposing (Dashboard, Panel)
import Api.Telemetry as Telemetry
import Context exposing (Context, Out(..))
import Copy.Dashboards as Copy
import Copy.Observe as Observe
import Explore
import Html exposing (Html)
import Json.Decode as D
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Explore.SaveDialog as SaveDialog
import Page.Services as Services
import Route
import Teams
import Time
import TimeRange exposing (Range)
import Ui.PanelChart as PanelChart
import Ui.RangeBar as RangeBar
import Ui.Signals as Signals


type alias Model =
    { query : Explore.Query
    , metric : Select.State String
    , kind : Select.State String
    , filter : FilterBar.State
    , range : Range
    , bar : RangeBar.State
    , paused : Bool
    , gen : Int
    , answer : Remote Telemetry.Query
    , services : List ServiceRow
    , target : Maybe Target
    , save : SaveDialog.Model
    , updating : Bool
    , keys : KlarApi.Keys
    }


{-| The panel the query came from.
-}
type alias Target =
    { dashboard : Int, panel : Int, loaded : Remote Dashboard }


type Msg
    = MetricMsg (Select.Msg String)
    | KindMsg (Select.Msg String)
    | SetAgg String
    | SetGroup String
    | FilterMsg FilterBar.Msg
    | RangeChanged Range
    | BarMsg RangeBar.Msg
    | TogglePause
    | Tick Time.Posix
    | Retry
    | Pick Int
    | Got Int (Result Remote.Problem Telemetry.Query)
    | GotServices (Result Remote.Problem (List ServiceRow))
    | GotTarget (Result Remote.Problem Dashboard)
    | OpenSave
    | SaveMsg SaveDialog.Msg
    | UpdatePanel
    | Updated (KlarApi.Reply Dashboard)


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx text =
    let
        l =
            Settings.locale ctx.settings

        list =
            Explore.readParams text

        number name =
            List.filter (Tuple.first >> (==) name) list |> List.head |> Maybe.andThen (Tuple.second >> String.toInt)

        target =
            Maybe.map2 (\d p -> { dashboard = d, panel = p, loaded = Remote.Loading }) (number "dashboard") (number "panel")

        model =
            read text
                { query = Explore.default
                , metric = Select.init "explore-metric"
                , kind = Select.init "explore-kind"
                , filter = FilterBar.init "explore-filter"
                , range = TimeRange.default
                , bar = RangeBar.init
                , paused = False
                , gen = 0
                , answer = Remote.Loading
                , services = []
                , target = target
                , save = SaveDialog.init ctx.keySeed
                , updating = False
                , keys = KlarApi.keys ctx.keySeed
                }
    in
    ( model
    , Cmd.batch
        [ fetch ctx model
        , Api.get l "/services?pageSize=200&sort=name&dir=asc" (KlarApi.pageDecoder Catalogue.serviceRowDecoder |> D.map .rows) GotServices
        , case target of
            Just t ->
                Dashboards.get l t.dashboard GotTarget

            Nothing ->
                Cmd.none
        ]
    , []
    )


{-| The query and the range the address says, and the controls set to them.
-}
read : String -> Model -> Model
read text model =
    let
        query =
            Explore.fromParams (Explore.readParams text)
    in
    { model
        | query = query
        , range = TimeRange.fromQuery text
        , metric = Select.setValue (Just query.metric) model.metric
        , kind = Select.setValue (Just query.kind) model.kind
        , filter = FilterBar.setRule query.scope model.filter
    }


address : Model -> String
address model =
    Route.href Route.Explore
        ++ "?"
        ++ Explore.params
            (Explore.toParams model.query
                ++ TimeRange.toParams model.range
                ++ (case model.target of
                        Just t ->
                            [ ( "dashboard", String.fromInt t.dashboard ), ( "panel", String.fromInt t.panel ) ]

                        Nothing ->
                            []
                   )
            )


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx text model =
    let
        next =
            read text model
    in
    if address next == address model then
        ( model, Cmd.none, [] )

    else
        ask ctx next |> (\( m, c, _ ) -> ( m, c, [] ))


fetch : Context -> Model -> Cmd Msg
fetch ctx model =
    let
        span =
            TimeRange.bounds (Signals.nowOf ctx.settings) model.range
    in
    Telemetry.queryBy (Settings.locale ctx.settings)
        { metric = model.query.metric
        , agg = model.query.agg
        , groupBy = Explore.groupOf model.query
        , scope = model.query.scope
        , since = span.since
        , until = span.until
        , compare = model.range.compare
        }
        (Got model.gen)


{-| Ask again and put the query in the address.
-}
ask : Context -> Model -> ( Model, Cmd Msg, List Out )
ask ctx model =
    let
        next =
            { model | gen = model.gen + 1, answer = Remote.refresh model.answer }
    in
    ( next, fetch ctx next, [ Replace (address next) ] )


{-| Another query: the old picture says nothing about it, so it does not stay under the new controls.
-}
change : Context -> (Explore.Query -> Explore.Query) -> Model -> ( Model, Cmd Msg, List Out )
change ctx with model =
    let
        query =
            with model.query
    in
    if query == model.query then
        ( model, Cmd.none, [] )

    else
        ask ctx { model | query = query, answer = Remote.Loading }


subscriptions : Model -> Sub Msg
subscriptions model =
    case ( model.paused, TimeRange.refreshMillis model.range.refresh ) of
        ( False, Just ms ) ->
            Time.every ms Tick

        _ ->
            Sub.none


fieldsOf : Context -> Model -> List (Rule.Field ServiceRow)
fieldsOf ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    (Rule.choiceField "service" (Copy.filterService l) (List.map (\s -> { value = s.key, label = s.name }) model.services) .key
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    )
        :: Services.fields l ctx


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        MetricMsg inner ->
            let
                ( metric, cmd ) =
                    Select.update inner model.metric
            in
            change ctx (\q -> { q | metric = Select.value metric |> Maybe.withDefault q.metric }) { model | metric = metric }
                |> andRun (Cmd.map MetricMsg cmd)

        KindMsg inner ->
            let
                ( kind, cmd ) =
                    Select.update inner model.kind
            in
            change ctx (\q -> { q | kind = Select.value kind |> Maybe.withDefault q.kind }) { model | kind = kind }
                |> andRun (Cmd.map KindMsg cmd)

        SetAgg agg ->
            change ctx (\q -> { q | agg = agg }) model

        SetGroup group ->
            change ctx (\q -> { q | groupBy = group }) model

        FilterMsg inner ->
            let
                ( filter, cmd ) =
                    FilterBar.update inner model.filter

                -- a filter that is still being written changes nothing
                scope =
                    Rule.settled (fieldsOf ctx model) (FilterBar.rule filter)
            in
            change ctx
                (\q ->
                    if scope == Rule.settled (fieldsOf ctx model) q.scope then
                        q

                    else
                        { q | scope = scope }
                )
                { model | filter = filter }
                |> andRun (Cmd.map FilterMsg cmd)

        RangeChanged range ->
            ask ctx { model | range = range }

        BarMsg inner ->
            let
                ( bar, cmd, picked ) =
                    RangeBar.update ctx.settings model.range inner model.bar

                shown =
                    { model | bar = bar }
            in
            (case picked of
                Just range ->
                    ask ctx { shown | range = range }

                Nothing ->
                    ( shown, Cmd.none, [] )
            )
                |> andRun (Cmd.map BarMsg cmd)

        TogglePause ->
            ( { model | paused = not model.paused }, Cmd.none, [] )

        Tick _ ->
            if model.paused || Remote.isRefreshing model.answer then
                ( model, Cmd.none, [] )

            else
                ask ctx model |> (\( m, c, _ ) -> ( m, c, [] ))

        Retry ->
            ask ctx model |> (\( m, c, _ ) -> ( m, c, [] ))

        Pick index ->
            case Signals.pickedAt model.answer index |> Maybe.andThen (\centre -> TimeRange.narrow (Signals.nowOf ctx.settings) centre model.range) of
                Just range ->
                    ask ctx { model | range = range }

                Nothing ->
                    ( model, Cmd.none, [] )

        Got gen result ->
            if gen /= model.gen then
                ( model, Cmd.none, [] )

            else
                ( { model | answer = Api.settle model.answer result |> Tuple.first }, Cmd.none, endedBy result )

        GotServices result ->
            -- without the list the service filter shows keys; the query works all the same
            ( { model | services = Result.withDefault [] result }, Cmd.none, endedBy result )

        GotTarget result ->
            ( { model | target = Maybe.map (\t -> { t | loaded = Api.settle t.loaded result |> Tuple.first }) model.target }, Cmd.none, endedBy result )

        OpenSave ->
            SaveDialog.open ctx (titleOf ctx model) model.save |> (\( save, cmd ) -> ( { model | save = save }, Cmd.map SaveMsg cmd, [] ))

        SaveMsg inner ->
            let
                ( save, cmd, event ) =
                    SaveDialog.update ctx model.query inner model.save
            in
            ( { model | save = save }
            , Cmd.map SaveMsg cmd
            , case event of
                SaveDialog.Added text ->
                    [ Notify Theme.Success text ]

                SaveDialog.SessionOver ->
                    [ SessionEnded ]

                SaveDialog.NoEvent ->
                    []
            )

        UpdatePanel ->
            case targetPanel model of
                Just ( dashboard, panel ) ->
                    let
                        ( keys, cmd ) =
                            Dashboards.save l
                                dashboard.row.id
                                { title = dashboard.row.title
                                , description = dashboard.row.description
                                , version = dashboard.version
                                , panels =
                                    List.map
                                        (\p ->
                                            if p.id == panel.id then
                                                { p | query = model.query }

                                            else
                                                p
                                        )
                                        dashboard.panels
                                }
                                Updated
                                model.keys
                    in
                    ( { model | updating = True, keys = keys }, cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Updated reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> wasUpdated l result { model | keys = keys })


wasUpdated : Locale -> Result Remote.Problem Dashboard -> Model -> ( Model, Cmd Msg, List Out )
wasUpdated l result model =
    case result of
        Ok dashboard ->
            ( { model | updating = False }
            , Cmd.none
            , [ Notify Theme.Success (Copy.updated l (targetPanel model |> Maybe.map (Tuple.second >> .title) |> Maybe.withDefault dashboard.row.title))
              , Go (Route.Dashboard dashboard.row.id)
              ]
            )

        Err failure ->
            -- after a conflict the newest version is fetched, so pressing again changes only this panel of it; when it is
            -- this panel's query that somebody else changed, they are told before they write over it
            let
                queryOf dashboard =
                    model.target |> Maybe.andThen (\t -> List.filter (.id >> (==) t.panel) dashboard.panels |> List.head |> Maybe.map .query)

                current =
                    Remote.extension "current" Dashboards.decoder failure

                sentence =
                    case Maybe.map2 Tuple.pair current (targetPanel model) of
                        Just ( now, ( _, seen ) ) ->
                            if queryOf now /= Nothing && queryOf now /= Just seen.query then
                                Copy.panelChanged l

                            else
                                Api.explain l failure

                        Nothing ->
                            Api.explain l failure
            in
            ( { model | updating = False }
            , case model.target of
                Just t ->
                    Dashboards.get l t.dashboard GotTarget

                Nothing ->
                    Cmd.none
            , Teams.ended failure ++ [ Notify Theme.Danger sentence ]
            )


andRun : Cmd Msg -> ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg, List Out )
andRun more ( model, cmd, outs ) =
    ( model, Cmd.batch [ cmd, more ], outs )


endedBy : Result Remote.Problem a -> List Out
endedBy result =
    case result of
        Err failure ->
            Teams.ended failure

        Ok _ ->
            []


targetPanel : Model -> Maybe ( Dashboard, Panel )
targetPanel model =
    model.target
        |> Maybe.andThen
            (\t ->
                Remote.toMaybe t.loaded
                    |> Maybe.andThen (\d -> List.filter (.id >> (==) t.panel) d.panels |> List.head |> Maybe.map (Tuple.pair d))
            )


titleOf : Context -> Model -> String
titleOf ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    case ( targetPanel model, Explore.groupOf model.query ) of
        ( Just ( _, panel ), _ ) ->
            panel.title

        ( Nothing, "none" ) ->
            Copy.metricName l model.query.metric

        ( Nothing, group ) ->
            Copy.titleBy l (Copy.metricName l model.query.metric) (Copy.groupName l group)



-- VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        q =
            model.query

        total =
            Remote.toMaybe model.answer |> Maybe.map (.series >> List.length) |> Maybe.withDefault 0
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Route.title l Route.Explore)
            , PageHeader.subtitle (Copy.exploreLead l)
            , PageHeader.actions (actions ctx model)
            ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            [ targetNote ctx model
            , RangeBar.view ctx.settings { range = model.range, paused = model.paused, state = model.bar, onRange = RangeChanged, onPause = TogglePause, onBar = BarMsg }
            , if model.paused then
                Text.caption (Observe.pausedNote l)

              else
                Html.text ""
            , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ Layout.stack [ Layout.width 200 ]
                    [ Select.view MetricMsg [ Select.label (Copy.metricLabel l), Select.options (List.map (\m -> Select.option m (Copy.metricName l m)) Explore.metrics), Select.settings ctx.settings ] model.metric ]
                , choice ctx { id = "explore-agg", label = Copy.aggregation l, name = Copy.aggregationName l, all = Explore.aggregations, now = q.agg, set = SetAgg }
                , choice ctx { id = "explore-group", label = Copy.groupLabel l, name = Copy.groupName l, all = Explore.groups, now = q.groupBy, set = SetGroup }
                , Layout.stack [ Layout.width 200 ]
                    [ Select.view KindMsg [ Select.label (Copy.kindLabel l), Select.options (List.map (\k -> Select.option k (Copy.kindName l k)) Explore.kinds), Select.settings ctx.settings ] model.kind ]
                ]
            , if q.metric == "error_rate" then
                Text.caption (Copy.rateNote l)

              else
                Html.text ""
            , if Explore.groupOf q /= q.groupBy then
                Text.caption (Copy.oneNumber l)

              else
                Html.text ""
            , FilterBar.view FilterMsg [ FilterBar.fields (fieldsOf ctx model), FilterBar.ariaLabel (Copy.scopeAria l), FilterBar.settings ctx.settings ] model.filter
            , PanelChart.view ctx.settings { id = "explore-chart", title = titleOf ctx { model | target = Nothing }, height = 340, query = q, retry = Retry, onPick = Pick } model.answer
            , if total > Explore.limit q.kind then
                Text.caption (Copy.shownOf l (Explore.limit q.kind) total)

              else
                Html.text ""
            ]
    , overlays = [ Overlay.map SaveMsg (SaveDialog.view ctx model.save) ]
    }


choice : Context -> { id : String, label : String, name : String -> String, all : List String, now : String, set : String -> Msg } -> Html Msg
choice ctx config =
    SegmentedControl.view
        [ SegmentedControl.id config.id
        , SegmentedControl.label config.label
        , SegmentedControl.options (List.map (\v -> SegmentedControl.option v (config.name v)) config.all)
        , SegmentedControl.selected config.now
        , SegmentedControl.onChange config.set
        , SegmentedControl.settings ctx.settings
        ]


actions : Context -> Model -> List (Html Msg)
actions ctx model =
    let
        l =
            Settings.locale ctx.settings

        save look =
            Button.view (look ++ [ Button.id "save-panel", Button.onClick OpenSave, Button.settings ctx.settings ]) (Copy.saveTo l)
    in
    if not (ctx.can "dashboard.edit") then
        []

    else
        case targetPanel model of
            Just ( dashboard, _ ) ->
                if Teams.owns ctx dashboard.row.teamId then
                    [ save []
                    , Button.view [ Button.primary, Button.id "update-panel", Button.loading model.updating, Button.onClick UpdatePanel, Button.settings ctx.settings ] (Copy.updatePanel l)
                    ]

                else
                    [ save [ Button.primary ] ]

            Nothing ->
                [ save [ Button.primary ] ]


targetNote : Context -> Model -> Html Msg
targetNote ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    case ( targetPanel model, Maybe.andThen (.loaded >> Remote.toMaybe) model.target ) of
        ( Just ( dashboard, panel ), _ ) ->
            Alert.view [ Alert.tone Theme.Info, Alert.id "explore-target", Alert.compact, Alert.settings ctx.settings ] (Copy.updating l panel.title dashboard.row.title)

        ( Nothing, Just _ ) ->
            Alert.view [ Alert.tone Theme.Warning, Alert.id "explore-target-gone", Alert.compact, Alert.settings ctx.settings ] (Copy.panelGone l)

        _ ->
            Html.text ""
