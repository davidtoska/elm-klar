module Page.Logs exposing (Model, Msg, init, shortcuts, subscriptions, update, urlChanged, view)

{-| Screen 7: the log explorer (plan 5.2). A scrolling `ServerList` over one million lines, the typed query as
the table's search (`q`), the chips as the rule, a histogram of the same query above, and a pane
beside the lines (`Page.Logs.Detail`). The range, the query and the chips are in the address.
-}

import Api
import Api.Logs as Logs exposing (Histogram, Line, Window)
import Browser.Dom
import Browser.Events
import Context exposing (Context, Out(..))
import Copy
import Copy.LogDetail as DetailCopy
import Copy.Logs as Copy
import Copy.Tail as TailCopy
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Splitter as Splitter
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Logs.Detail as Detail
import Page.Logs.Filter exposing (addCondition, fields, levelTone)
import Page.Logs.Patterns as Patterns
import Route
import Task
import Time
import TimeRange exposing (Range)
import Ui
import Ui.LogKeys as LogKeys
import Ui.RangeBar as RangeBar
import Ui.Signals as Signals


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
    , detail : Detail.Model
    , patterns : Patterns.Model
    , counter : Int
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
    | DetailMsg Detail.Msg
    | PatternsMsg Patterns.Msg
    | ShowPatterns Bool
    | GotViews (Result Api.Failure (List SavedViews.SavedView))
    | ViewsSaved (Result Api.Failure ())
    | SplitMsg Splitter.Msg
    | HelpMsg Popover.Msg
    | Resized Int
    | GotViewport Int
    | RetryHistogram
    | Focus String
    | OnSelected (Line -> Msg)


{-| The page's keys (Ui.LogKeys), in the root list the shell listens to.
-}
shortcuts : Context -> (Msg -> msg) -> List (Shortcut.Shortcut msg)
shortcuts ctx wrap =
    LogKeys.shortcuts ctx.settings
        { focus = Focus >> wrap, pause = wrap TogglePause, filter = wrap (OnSelected FilterService), exclude = wrap (OnSelected ExcludeHost), context = wrap (OnSelected ShowContext) }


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
            , detail = Detail.init
            , patterns = Patterns.init
            , counter = 0
            , split = Splitter.init "log-split" [ Splitter.percent 62, Splitter.percent 38 ]
            , help = Popover.init "query-help"
            , width = 0
            }

        ( next, cmd, outs ) =
            follow ctx model step
    in
    ( next
    , Cmd.batch [ cmd, loadViews ctx, Task.perform (\v -> GotViewport (round v.viewport.width)) Browser.Dom.getViewport ]
    , outs
    )


loadViews : Context -> Cmd Msg
loadViews ctx =
    Api.get (Settings.locale ctx.settings)
        "/saved-views/logs"
        (D.list (D.maybe SavedViews.decoder) |> D.map (List.filterMap identity))
        GotViews


{-| The person's own views, whole. The shared, locked ones are the server's and are not in the step's `save`.
-}
saveViews : Context -> List SavedViews.SavedView -> Model -> ( Model, Cmd Msg )
saveViews ctx views model =
    ( { model | counter = model.counter + 1 }
    , Api.send (Settings.locale ctx.settings)
        "PUT"
        "/saved-views/logs"
        (ctx.keySeed ++ "-log-views-" ++ String.fromInt model.counter)
        (Just (E.list SavedViews.encode views))
        (D.succeed ())
        ViewsSaved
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

        ( counted, histCmd ) =
            if key /= model.histKey then
                fetchHistogram ctx { moved | histKey = key }

            else
                ( moved, Cmd.none )

        ( detail, detailCmd ) =
            Detail.refilter ctx (Logs.facetsPath counted.window (ServerList.query counted.list).search (ServerList.rule counted.list)) counted.detail

        ( patterns, patternsCmd ) =
            Patterns.refilter ctx
                (String.contains "\"pattern\"" (E.encode 0 (Rule.encode (ServerList.rule counted.list))))
                (Logs.patternsPath counted.window (ServerList.query counted.list).search (ServerList.rule counted.list))
                counted.patterns

        panes =
            { counted | detail = detail, patterns = patterns }

        ( shown, saveCmd ) =
            case step.save of
                Just views ->
                    saveViews ctx views panes

                Nothing ->
                    ( panes, Cmd.none )
    in
    ( shown
    , Cmd.batch (Cmd.map ListMsg step.cmd :: histCmd :: Cmd.map DetailMsg detailCmd :: Cmd.map PatternsMsg patternsCmd :: saveCmd :: List.map (fetchLines ctx moved.window) step.requests)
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

        Focus id ->
            if id == "" then
                ( model, Cmd.none, [] )

            else
                ( model, Klar.focus id (Focus ""), [] )

        OnSelected toMsg ->
            Maybe.map (\line -> update ctx (toMsg line) model) (Detail.selected model.detail) |> Maybe.withDefault ( model, Cmd.none, [] )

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
            Detail.open ctx line model.detail |> (\( d, c ) -> ( { model | detail = d }, Cmd.map DetailMsg c, [] ))

        ShowContext line ->
            Detail.showContext ctx line model.detail |> (\( d, c ) -> ( { model | detail = d }, Cmd.map DetailMsg c, [] ))

        DetailMsg inner ->
            let
                ( detail, cmd, asks ) =
                    Detail.update ctx inner model.detail

                shown =
                    { model | detail = detail }
            in
            case asks of
                (Detail.Filter change) :: _ ->
                    follow ctx shown (ServerList.setRule (change (ServerList.rule model.list)) model.list)
                        |> (\( m, c, o ) -> ( m, Cmd.batch [ Cmd.map DetailMsg cmd, c ], o ))

                Detail.Ended :: _ ->
                    ( shown, Cmd.none, [ SessionEnded ] )

                [] ->
                    ( shown, Cmd.map DetailMsg cmd, [] )

        ShowPatterns on ->
            Patterns.show ctx on model.patterns |> (\( ps, c ) -> ( { model | patterns = ps }, Cmd.map PatternsMsg c, [] ))

        PatternsMsg inner ->
            let
                ( patterns, cmd, ended ) =
                    Patterns.update ctx inner model.patterns

                shown =
                    { model | patterns = patterns }
            in
            if ended then
                ( shown, Cmd.none, [ SessionEnded ] )

            else
                case Patterns.picked inner of
                    Just number ->
                        follow ctx shown (ServerList.setRule (Rule.setConditionOn "pattern" (Just (Rule.is "pattern" number)) (ServerList.rule model.list)) model.list)

                    Nothing ->
                        ( shown, Cmd.map PatternsMsg cmd, [] )

        GotViews (Ok views) ->
            follow ctx model (ServerList.setViews views model.list)

        GotViews (Err failure) ->
            -- the lines are what the page is for: without the views it still works
            ( model, Cmd.none, sessionOr [] failure )

        ViewsSaved (Ok ()) ->
            ( model, Cmd.none, [] )

        ViewsSaved (Err failure) ->
            ( model, Cmd.none, sessionOr [ Notify Theme.Danger failure.message ] failure )

        FilterService line ->
            follow ctx model (ServerList.setRule (Rule.setConditionOn "service" (Just (Rule.is "service" line.serviceKey)) (ServerList.rule model.list)) model.list)

        ExcludeHost line ->
            follow ctx model (ServerList.setRule (addCondition (ServerList.rule model.list) (Rule.when "host" Rule.IsNot [ line.host ])) model.list)

        SplitMsg inner ->
            Splitter.update inner model.split |> (\( s, c ) -> ( { model | split = s }, Cmd.map SplitMsg c, [] ))

        HelpMsg inner ->
            Popover.update inner model.help |> (\( p, c ) -> ( { model | help = p }, Cmd.map HelpMsg c, [] ))

        Resized width ->
            ( { model | width = width }, Cmd.none, [] )

        GotViewport width ->
            ( { model | width = width }, Cmd.none, [] )


{-| The query and the rule of the address, without the range: what the live tail takes over.
-}
filterOf : ServerList.State String Line -> String
filterOf list =
    ServerList.toQueryString list
        |> String.split "&"
        |> List.filter (\pair -> String.startsWith "search=" pair || String.startsWith "rule=" pair)
        |> String.join "&"


sessionOr : List Out -> Api.Failure -> List Out
sessionOr outs failure =
    if Api.endsSession failure then
        [ SessionEnded ]

    else
        outs



-- VIEW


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
            Table.badge (id "level") (Copy.columnLevel l) (\line -> ( levelTone line.level, line.level )) [ Table.width 96, Table.unsortable ]

        message =
            Table.text (id "message") (Copy.columnMessage l) .message [ Table.minWidth 200, Table.unsortable ]
    in
    if isNarrow then
        [ time, level, message ]

    else
        [ time
        , level
        , Table.text (id "service") (Copy.columnService l) .serviceKey [ Table.width 130, Table.unsortable ]
        , message
        , Table.text (id "host") (Copy.columnHost l) .host [ Table.width 130, Table.unsortable ]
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

            -- KLAR GAP: a time label is as wide as its share of the axis, so one of few under the newest bar runs out of
            -- the page and makes it scroll sideways; with room for 16, each of the 13 bars of an hour has its own
            , Chart.maxLabels 16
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
                , Table.currentRow (\line -> Maybe.map .id (Detail.selected model.detail) == Just line.id)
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
                        (Button.view [ Button.id "go-live", Button.icon Icon.play, Button.href (Link.internal (Route.href Route.Tail ++ "?" ++ filterOf model.list)), Button.settings ctx.settings ] (TailCopy.group l))
                    , Just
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
            , Layout.row [ Layout.gap 2, Layout.alignStart, Layout.wrap ]
                [ SegmentedControl.view
                    [ SegmentedControl.id "log-mode"
                    , SegmentedControl.label (TailCopy.showAs l)
                    , SegmentedControl.labelHidden
                    , SegmentedControl.options [ SegmentedControl.option False (TailCopy.linesMode l), SegmentedControl.option True (TailCopy.patternsMode l) ]
                    , SegmentedControl.selected (Patterns.shown model.patterns)
                    , SegmentedControl.onChange ShowPatterns
                    , SegmentedControl.settings ctx.settings
                    ]
                , ServerList.viewSavedViews ListMsg [ SavedViews.label (DetailCopy.viewsLabel l), SavedViews.settings ctx.settings ] model.list
                , ServerList.viewFilterBar ListMsg
                    [ FilterBar.fields (fields l (Patterns.names model.patterns)), FilterBar.ariaLabel (Copy.logsAria l), FilterBar.settings ctx.settings ]
                    model.list
                ]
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
                [ Splitter.pane (Copy.logsAria l)
                    (if Patterns.shown model.patterns then
                        Html.map PatternsMsg (Patterns.view ctx (narrow model) model.patterns)

                     else
                        table
                    )
                    |> Splitter.minPixels 200
                , Splitter.pane (Copy.detailAria l) (Html.map DetailMsg (Detail.view ctx (ServerList.rule model.list) model.detail)) |> Splitter.minPixels 200
                ]
            ]
    , overlays = []
    }
