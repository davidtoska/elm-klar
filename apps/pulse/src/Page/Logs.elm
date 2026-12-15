module Page.Logs exposing (Model, Msg, init, subscriptions, update, urlChanged, view)

{-| Screen 7: the log explorer (plan 5.2). A scrolling `ServerList` over one million lines, the typed query as
the table's search (`q`), the chips as the rule, a histogram of the same query above, and a detail pane with
the Event and Context tabs. The range, the query and the chips are in the address.
-}

import Api
import Api.Logs as Logs exposing (Histogram, Line, Window)
import Browser.Dom
import Browser.Events
import Context exposing (Context, Out(..))
import Copy
import Copy.Logs as Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.JsonViewer as JsonViewer
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Splitter as Splitter
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Task
import Time
import TimeRange exposing (Range)
import Ui
import Ui.RangeBar as RangeBar
import Ui.Signals as Signals


type DetailTab
    = Event
    | Around


type alias Model =
    { list : ServerList.State String Line
    , last : Maybe ServerList.Request
    , range : Range
    , bar : RangeBar.State
    , paused : Bool
    , window : Window
    , hist : Remote Histogram
    , histKey : String
    , histGen : Int
    , capped : Maybe Int
    , problem : Maybe String
    , selected : Maybe Line
    , detail : Remote D.Value
    , context : Remote Logs.Context
    , contextFor : Maybe Int
    , tabs : Tabs.State DetailTab
    , viewer : JsonViewer.State
    , split : Splitter.State
    , help : Popover.State
    , width : Int
    }


type Msg
    = ListMsg (ServerList.Msg Line)
    | GotLines ServerList.Request (Result Api.Failure Logs.Lines)
    | GotHistogram Int (Result Api.Failure Histogram)
    | RangeChanged Range
    | BarMsg RangeBar.Msg
    | PickPoint Int
    | TogglePause
    | Tick Time.Posix
    | Open Line
    | ShowContext Line
    | FilterService Line
    | ExcludeHost Line
    | TabsMsg (Tabs.Msg DetailTab)
    | GotDetail Int (Result Api.Failure D.Value)
    | GotContext Int (Result Api.Failure Logs.Context)
    | ViewerMsg JsonViewer.Msg
    | SplitMsg Splitter.Msg
    | HelpMsg Popover.Msg
    | Resized Int
    | GotViewport Int
    | RetryHistogram
    | RetryDetail
    | RetryContext


narrow : Model -> Bool
narrow model =
    model.width > 0 && model.width < 700


windowOf : Context -> Range -> Window
windowOf ctx range =
    Logs.roundWindow (TimeRange.bounds (Signals.nowOf ctx.settings) range)


windowParams : Window -> List ( String, String )
windowParams window =
    [ ( "since", String.fromInt window.since ), ( "until", String.fromInt window.until ) ]


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        range =
            TimeRange.fromQuery query

        window =
            windowOf ctx range

        base =
            (ServerList.initScrolling "logs" []).state

        step =
            withWindow window (ServerList.fromQueryString query base)

        model =
            { list = base
            , last = Nothing
            , range = range
            , bar = RangeBar.init
            , paused = False
            , window = window
            , hist = Remote.Loading
            , histKey = ""
            , histGen = 0
            , capped = Nothing
            , problem = Nothing
            , selected = Nothing
            , detail = Remote.Loading
            , context = Remote.Loading
            , contextFor = Nothing
            , tabs = Tabs.init "log-tabs" Event
            , viewer = JsonViewer.init "log-json" |> JsonViewer.expandAll
            , split = Splitter.init "log-split" [ Splitter.percent 62, Splitter.percent 38 ]
            , help = Popover.init "query-help"
            , width = 0
            }

        ( next, cmd, outs ) =
            follow ctx model step
    in
    ( next
    , Cmd.batch [ cmd, Task.perform (\v -> GotViewport (round v.viewport.width)) Browser.Dom.getViewport ]
    , outs
    )


{-| The range goes in after the address is read (reading it forgets the page's own parameters); whatever
the list then asks for is the first request, or the list asks again.
-}
withWindow : Window -> ServerList.Step String Line -> ServerList.Step String Line
withWindow window read =
    let
        next =
            ServerList.setParams (windowParams window) read.state
    in
    if not (List.isEmpty next.requests) then
        next

    else if not (List.isEmpty read.requests) then
        read

    else
        ServerList.refresh read.state


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Browser.Events.onResize (\w _ -> Resized w)
        , case ( model.paused, TimeRange.refreshMillis model.range.refresh ) of
            ( False, Just ms ) ->
                Time.every ms Tick

            _ ->
                Sub.none
        ]


address : Model -> String
address model =
    "/logs?"
        ++ String.join "&" (List.filter (not << String.isEmpty) [ ServerList.toQueryString model.list, TimeRange.toQuery model.range ])


histogramKey : Model -> String
histogramKey model =
    String.join "|"
        [ String.fromInt model.window.since
        , String.fromInt model.window.until
        , (ServerList.query model.list).search
        , E.encode 0 (Rule.encode (ServerList.rule model.list))
        ]


follow : Context -> Model -> ServerList.Step String Line -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    let
        last =
            List.head (List.reverse step.requests)

        moved =
            { model | list = step.state, last = Maybe.map Just last |> Maybe.withDefault model.last }

        key =
            histogramKey moved

        ( shown, histCmd ) =
            if key /= model.histKey then
                fetchHistogram ctx { moved | histKey = key }

            else
                ( moved, Cmd.none )
    in
    ( shown
    , Cmd.batch (Cmd.map ListMsg step.cmd :: histCmd :: List.map (fetchLines ctx moved.window) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (address shown) ]
    )


fetchLines : Context -> Window -> ServerList.Request -> Cmd Msg
fetchLines ctx window request =
    Api.get (Settings.locale ctx.settings) (Logs.linesPath window request) Logs.linesDecoder (GotLines request)


fetchHistogram : Context -> Model -> ( Model, Cmd Msg )
fetchHistogram ctx model =
    let
        gen =
            model.histGen + 1
    in
    ( { model | histGen = gen }
    , Api.get (Settings.locale ctx.settings)
        (Logs.histogramPath model.window (ServerList.query model.list).search (ServerList.rule model.list))
        Logs.histogramDecoder
        (GotHistogram gen)
    )


{-| A new range: the window moves, so the list starts again at the top (the parameters changed).
-}
newRange : Context -> Range -> Model -> ( Model, Cmd Msg, List Out )
newRange ctx range model =
    let
        window =
            windowOf ctx range

        moved =
            { model | range = range, window = window }
    in
    if window == model.window then
        ( moved, Cmd.none, [ Replace (address moved) ] )

    else
        follow ctx moved (ServerList.setParams (windowParams window) model.list)


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    let
        range =
            TimeRange.fromQuery query
    in
    if range /= model.range then
        newRange ctx range model

    else if ServerList.toQueryString model.list == String.join "&" (List.filter (\p -> not (String.startsWith "range=" p || String.startsWith "since=" p || String.startsWith "until=" p || String.startsWith "refresh=" p || String.startsWith "compare=" p)) (String.split "&" (String.replace "?" "" query))) then
        ( model, Cmd.none, [] )

    else
        follow ctx model (withWindow model.window (ServerList.fromQueryString query model.list))


fetchDetail : Context -> Model -> Line -> ( Model, Cmd Msg )
fetchDetail ctx model line =
    ( { model | selected = Just line, detail = Remote.Loading }
    , Api.get (Settings.locale ctx.settings) ("/logs/" ++ String.fromInt line.id) D.value (GotDetail line.id)
    )


fetchContext : Context -> Model -> Line -> ( Model, Cmd Msg )
fetchContext ctx model line =
    if model.contextFor == Just line.id then
        ( model, Cmd.none )

    else
        ( { model | contextFor = Just line.id, context = Remote.Loading }
        , Api.get (Settings.locale ctx.settings) (Logs.contextPath line.id) Logs.contextDecoder (GotContext line.id)
        )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        GotLines request (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                let
                    step =
                        ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list
                in
                follow ctx
                    { model
                        | problem =
                            if failure.status == 422 then
                                Just failure.message

                            else
                                Nothing
                    }
                    step

        GotLines request (Ok lines) ->
            follow ctx
                { model
                    | problem = Nothing
                    , capped =
                        if lines.capped then
                            Just lines.scanned

                        else
                            Nothing
                }
                (ServerList.update (ServerList.got request (Ok lines.answer)) model.list)

        GotHistogram gen result ->
            if gen /= model.histGen then
                ( model, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        if Api.endsSession failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else if failure.status == 422 then
                            -- the list says why; the chart keeps what it drew
                            ( model, Cmd.none, [] )

                        else
                            ( { model | hist = Remote.settle model.hist (Err (Api.toProblem failure)) }, Cmd.none, [] )

                    Ok histogram ->
                        ( { model | hist = Remote.settle model.hist (Ok histogram) }, Cmd.none, [] )

        RetryHistogram ->
            fetchHistogram ctx { model | hist = Remote.refresh model.hist } |> (\( m, c ) -> ( m, c, [] ))

        RetryDetail ->
            case model.selected of
                Just line ->
                    fetchDetail ctx model line |> (\( m, c ) -> ( m, c, [] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        RetryContext ->
            case model.selected of
                Just line ->
                    fetchContext ctx { model | contextFor = Nothing } line |> (\( m, c ) -> ( m, c, [] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        RangeChanged range ->
            newRange ctx range model

        BarMsg inner ->
            let
                ( bar, barCmd, picked ) =
                    RangeBar.update ctx.settings model.range inner model.bar

                shown =
                    { model | bar = bar }
            in
            case picked of
                Just range ->
                    newRange ctx range shown |> (\( m, c, o ) -> ( m, Cmd.batch [ c, Cmd.map BarMsg barCmd ], o ))

                Nothing ->
                    ( shown, Cmd.map BarMsg barCmd, [] )

        PickPoint index ->
            let
                centre =
                    Remote.toMaybe model.hist
                        |> Maybe.andThen (\h -> List.drop index h.buckets |> List.head |> Maybe.map (\b -> b.at + h.stepSeconds * 500))
            in
            case Maybe.andThen (\c -> TimeRange.narrow (Signals.nowOf ctx.settings) c model.range) centre of
                Just range ->
                    newRange ctx range model

                Nothing ->
                    ( model, Cmd.none, [] )

        TogglePause ->
            ( { model | paused = not model.paused }, Cmd.none, [] )

        Tick _ ->
            if model.paused then
                ( model, Cmd.none, [] )

            else
                let
                    window =
                        windowOf ctx model.range
                in
                if window /= model.window then
                    follow ctx { model | window = window } (ServerList.setParams (windowParams window) model.list)

                else
                    follow ctx model (ServerList.refresh model.list)

        Open line ->
            let
                ( shown, cmd ) =
                    fetchDetail ctx model line

                ( withContext, contextCmd ) =
                    if Tabs.active shown.tabs == Around then
                        fetchContext ctx shown line

                    else
                        ( shown, Cmd.none )
            in
            ( withContext, Cmd.batch [ cmd, contextCmd ], [] )

        ShowContext line ->
            let
                ( shown, cmd ) =
                    fetchDetail ctx { model | tabs = Tabs.setActive Around model.tabs } line

                ( withContext, contextCmd ) =
                    fetchContext ctx shown line
            in
            ( withContext, Cmd.batch [ cmd, contextCmd ], [] )

        FilterService line ->
            follow ctx model (ServerList.setRule (addCondition (ServerList.rule model.list) (Rule.is "service" line.serviceKey)) model.list)

        ExcludeHost line ->
            follow ctx model (ServerList.setRule (addCondition (ServerList.rule model.list) (Rule.when "host" Rule.IsNot [ line.host ])) model.list)

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                shown =
                    { model | tabs = tabs }
            in
            case ( Tabs.active tabs, model.selected ) of
                ( Around, Just line ) ->
                    fetchContext ctx shown line |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map TabsMsg cmd, c ], [] ))

                _ ->
                    ( shown, Cmd.map TabsMsg cmd, [] )

        GotDetail id result ->
            if Maybe.map .id model.selected /= Just id then
                ( model, Cmd.none, [] )

            else
                settleInto (\remote -> { model | detail = remote }) model.detail result

        GotContext id result ->
            if model.contextFor /= Just id then
                ( model, Cmd.none, [] )

            else
                settleInto (\remote -> { model | context = remote }) model.context result

        ViewerMsg inner ->
            JsonViewer.update inner model.viewer |> (\( v, c ) -> ( { model | viewer = v }, Cmd.map ViewerMsg c, [] ))

        SplitMsg inner ->
            Splitter.update inner model.split |> (\( s, c ) -> ( { model | split = s }, Cmd.map SplitMsg c, [] ))

        HelpMsg inner ->
            Popover.update inner model.help |> (\( p, c ) -> ( { model | help = p }, Cmd.map HelpMsg c, [] ))

        Resized width ->
            ( { model | width = width }, Cmd.none, [] )

        GotViewport width ->
            ( { model | width = width }, Cmd.none, [] )


settleInto : (Remote a -> Model) -> Remote a -> Result Api.Failure a -> ( Model, Cmd Msg, List Out )
settleInto put remote result =
    case Api.settle remote result of
        ( settled, True ) ->
            ( put settled, Cmd.none, [ SessionEnded ] )

        ( settled, False ) ->
            ( put settled, Cmd.none, [] )


addCondition : Rule.Rule -> Rule.Rule -> Rule.Rule
addCondition current extra =
    if Rule.isEmpty current then
        extra

    else
        Rule.allOf [ current, extra ]



-- VIEW


fields : Locale -> List (Rule.Field Line)
fields l =
    [ Rule.textField "service" (Copy.filterService l) .serviceKey |> Rule.withOperators [ Rule.Is, Rule.IsNot ]
    , Rule.choiceField "level"
        (Copy.filterLevel l)
        (List.map (\v -> { value = v, label = v }) [ "debug", "info", "warn", "error", "fatal" ])
        .level
        |> Rule.withOperators [ Rule.Is, Rule.IsNot, Rule.IsAnyOf ]
    , Rule.textField "host" (Copy.filterHost l) .host |> Rule.withOperators [ Rule.Is, Rule.IsNot ]
    , Rule.numberField "status" (Copy.filterStatus l) (.status >> Maybe.map toFloat)
    , Rule.numberField "duration" (Copy.filterDuration l) (\_ -> Nothing)
    ]


levelTone : String -> Theme.Tone
levelTone level =
    case level of
        "error" ->
            Theme.Danger

        "fatal" ->
            Theme.Danger

        "warn" ->
            Theme.Warning

        _ ->
            Theme.Neutral


columns : Context -> Bool -> List (Table.Column Line Msg)
columns ctx isNarrow =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId

        time =
            Table.text (id "time") (Copy.columnTime l) (\line -> Ui.clock ctx.settings (Time.millisToPosix line.ts)) [ Table.width 110, Table.unsortable ]

        level =
            Table.badge (id "level") (Copy.columnLevel l) (\line -> ( levelTone line.level, line.level )) [ Table.width 80, Table.unsortable ]

        message =
            Table.text (id "message") (Copy.columnMessage l) .message [ Table.minWidth 200, Table.unsortable ]
    in
    if isNarrow then
        [ time, level, message ]

    else
        [ time
        , level
        , Table.text (id "service") (Copy.columnService l) .serviceKey [ Table.width 130, Table.unsortable ]
        , Table.text (id "host") (Copy.columnHost l) .host [ Table.width 130, Table.unsortable ]
        , message
        ]


histogramView : Context -> Model -> Html Msg
histogramView ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 2 ]
        [ Chart.barRemote
            [ Chart.id "log-histogram"
            , Chart.title (Copy.histogramAria l)
            , Chart.ariaLabel (Copy.histogramAria l)
            , Chart.height 140
            , Chart.stacked
            , Chart.onRetry RetryHistogram
            , Chart.onSelect PickPoint
            , Chart.settings ctx.settings
            ]
            (Remote.map
                (\h ->
                    Chart.byTime (List.map (.at >> Time.millisToPosix) h.buckets)
                        [ Chart.series (Copy.histogramLines l) (List.map (\b -> toFloat (b.total - b.errors)) h.buckets)
                        , Chart.series (Copy.histogramErrors l) (List.map (.errors >> toFloat) h.buckets) |> Chart.withTone Theme.Danger
                        ]
                )
                model.hist
            )
        , case Remote.toMaybe model.hist of
            Just h ->
                if h.capped then
                    Text.caption (Copy.histogramScanned l)

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        ]


contextView : Context -> Model -> Html Msg
contextView ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Html.div []
        (RemoteView.view [ RemoteView.id "log-context", RemoteView.onRetry RetryContext, RemoteView.settings ctx.settings ]
            model.context
            (\found ->
                if List.length found.lines <= 1 then
                    [ Text.muted (Copy.contextEmpty l) ]

                else
                    [ Html.ol [ Attr.attribute "aria-label" (Copy.contextTab l), Attr.attribute "data-count" (String.fromInt (List.length found.lines)) ]
                        (List.map
                            (\line ->
                                Html.li
                                    (if line.id == found.anchor then
                                        [ Attr.attribute "aria-current" "true" ]

                                     else
                                        []
                                    )
                                    [ (if line.id == found.anchor then
                                        Text.strong

                                       else
                                        Text.mono
                                      )
                                        (Ui.clock ctx.settings (Time.millisToPosix line.ts) ++ "  " ++ line.level ++ "  " ++ line.message)
                                    ]
                            )
                            found.lines
                        )
                    ]
            )
        )


detailView : Context -> Model -> Html Msg
detailView ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    case model.selected of
        Nothing ->
            Text.muted (Copy.detailEmpty l)

        Just _ ->
            Tabs.view TabsMsg
                [ Tabs.ariaLabel (Copy.detailAria l)
                , Tabs.settings ctx.settings
                , Tabs.tabs
                    [ Tabs.tab Event (Copy.eventTab l)
                        |> Tabs.withPanel
                            (\_ ->
                                Html.div []
                                    (RemoteView.view [ RemoteView.id "log-detail", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ]
                                        model.detail
                                        (\value -> [ JsonViewer.view ViewerMsg [ JsonViewer.rootLabel "event", JsonViewer.ariaLabel (Copy.eventTab l), JsonViewer.maxHeight 420, JsonViewer.settings ctx.settings ] model.viewer value ])
                                    )
                            )
                    , Tabs.tab Around (Copy.contextTab l)
                        |> Tabs.withPanel (\_ -> contextView ctx model)
                    ]
                ]
                model.tabs


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        csv =
            case model.last of
                Just request ->
                    Logs.exportPath model.window request

                Nothing ->
                    "/logs/export.csv"

        table =
            ServerList.viewTable ListMsg
                [ Table.columns (columns ctx (narrow model))
                , Table.rowId Ids.string (.id >> String.fromInt)
                , Table.rowLabel .message
                , Table.ariaLabel (Copy.logsAria l)
                , Table.searchable
                , Table.searchPlaceholder (Copy.searchPlaceholder l)
                , Table.onRowClick Open
                , Table.currentRow (\line -> Maybe.map .id model.selected == Just line.id)
                , Table.rowActions
                    (\line ->
                        [ Menu.item (Copy.filterService_ l line.serviceKey) (FilterService line)
                        , Menu.item (Copy.excludeHost l line.host) (ExcludeHost line)
                        , Menu.item (Copy.showContext l) (ShowContext line)
                        ]
                    )
                , Table.maxHeight 520
                , Table.settings ctx.settings
                ]
                model.list
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.logsTitle l)
            , PageHeader.subtitle (Copy.logsLead l)
            , PageHeader.actions
                (List.filterMap identity
                    [ Just
                        (Popover.view HelpMsg
                            [ Popover.title (Copy.queryHelpTitle l), Popover.closeButton, Popover.icon Icon.info, Popover.settings ctx.settings ]
                            model.help
                            (Copy.queryHelpTitle l)
                            (List.map Text.paragraph (Copy.queryHelpBody l))
                        )
                    , if ctx.can "logs.export" then
                        Just (Html.a [ Attr.href ("/api" ++ csv), Attr.attribute "download" "logs.csv", Attr.id "export-logs" ] [ Text.text (Copy.exportCsv l) ])

                      else
                        Nothing
                    ]
                )
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ RangeBar.viewWithout ctx.settings { range = model.range, paused = model.paused, state = model.bar, onRange = RangeChanged, onPause = TogglePause, onBar = BarMsg }
            , case model.problem of
                Just message ->
                    Alert.view [ Alert.id "log-query-problem", Alert.tone Theme.Danger, Alert.compact, Alert.settings ctx.settings ]
                        (Copy.queryProblem l ++ ": " ++ message)

                Nothing ->
                    Html.text ""
            , case model.capped of
                Just scanned ->
                    Alert.view [ Alert.id "log-capped", Alert.tone Theme.Warning, Alert.compact, Alert.settings ctx.settings ] (Copy.cappedAlert l scanned)

                Nothing ->
                    Html.text ""
            , histogramView ctx model
            , ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields l), FilterBar.ariaLabel (Copy.logsAria l), FilterBar.settings ctx.settings ]
                model.list
            , Splitter.view SplitMsg
                ([ Splitter.height
                    (if narrow model then
                        980

                     else
                        600
                    )
                 , Splitter.settings ctx.settings
                 ]
                    ++ (if narrow model then
                            [ Splitter.stacked ]

                        else
                            []
                       )
                )
                model.split
                [ Splitter.pane (Copy.logsAria l) table |> Splitter.minPixels 200
                , Splitter.pane (Copy.detailAria l) (detailView ctx model) |> Splitter.minPixels 200
                ]
            ]
    , overlays = []
    }
