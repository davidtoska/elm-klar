module Page.Logs exposing (Model, Msg, failure, init, overlays, update, view)

{-| Screens 5 and 6: the log explorer (a scrolling ServerList over a million rows, search,
a rule filter sent as `rule`, sorting on the indexed columns only) and the drawer with one
line, the lines around it and the count of lines with the same trace.
-}

import Api exposing (Failure, LogDetail, LogRow)
import Html exposing (Html)
import Json.Encode as E
import Klar.Badge as Badge
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Text as Text
import Session exposing (Context, tr)
import Url.Builder


type alias Model =
    { list : ServerList.State Int LogRow
    , drawer : Drawer.State
    , detail : Remote LogDetail
    , open : Maybe Int
    }


type Msg
    = ListMsg (ServerList.Msg LogRow)
    | Open LogRow
    | GotDetail Int (Result Failure LogDetail)
    | DrawerMsg Drawer.Msg
    | RetryDetail


init : ( Model, Cmd Msg )
init =
    let
        step =
            ServerList.initScrolling "logs" []
    in
    ( { list = step.state, drawer = Drawer.init "log-drawer", detail = Remote.NotAsked, open = Nothing }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map fetch step.requests)
    )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotDetail _ (Err f) ->
            Just f

        _ ->
            Nothing


{-| The question of the list as the server reads it. Sorting is offered on time, service and
level only (the indexed columns), so the sort sent is always one the server accepts.
-}
fetch : ServerList.Request -> Cmd Msg
fetch req =
    let
        sortParams =
            case req.query.sort of
                ( column, direction ) :: _ ->
                    [ Url.Builder.string "sort" (Table.columnName column)
                    , Url.Builder.string "dir"
                        (if direction == Table.Descending then
                            "desc"

                         else
                            "asc"
                        )
                    ]

                [] ->
                    []

        ruleParams =
            if Rule.isEmpty req.rule then
                []

            else
                [ Url.Builder.string "rule" (E.encode 0 (Rule.encode (Rule.settled (fields Nothing) req.rule))) ]

        searchParams =
            if String.isEmpty req.query.search then
                []

            else
                [ Url.Builder.string "q" req.query.search ]

        path =
            "/logs"
                ++ Url.Builder.toQuery
                    ([ Url.Builder.int "offset" req.offset, Url.Builder.int "limit" req.limit ]
                        ++ searchParams
                        ++ sortParams
                        ++ ruleParams
                    )
    in
    Api.get path
        Api.pagedLogs
        (\result -> ListMsg (ServerList.got req (Result.mapError Api.failureProblem result)))


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        ListMsg inner ->
            let
                step =
                    ServerList.update inner model.list
            in
            ( { model | list = step.state }
            , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map fetch step.requests)
            )

        Open row ->
            let
                -- klar-lint: verified a row of Table.onRowClick has no id of ours; Klar.Drawer docs say pass "" and focus returns to the row
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, open = Just row.id, detail = Remote.Loading }
            , Cmd.batch [ Cmd.map DrawerMsg cmd, Api.get ("/logs/" ++ String.fromInt row.id) Api.logDetailDecoder (GotDetail row.id) ]
            )

        RetryDetail ->
            case model.open of
                Just id ->
                    ( { model | detail = Remote.refresh model.detail }, Api.get ("/logs/" ++ String.fromInt id) Api.logDetailDecoder (GotDetail id) )

                Nothing ->
                    ( model, Cmd.none )

        GotDetail id result ->
            if model.open /= Just id then
                ( model, Cmd.none )

            else
                ( { model | detail = Remote.settle model.detail (Result.mapError Api.failureProblem result) }, Cmd.none )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd )


fields : Maybe Context -> List (Rule.Field LogRow)
fields ctx =
    let
        t en nb =
            case ctx of
                Just c ->
                    tr c.settings en nb

                Nothing ->
                    en
    in
    [ Rule.choiceField "service" (t "Service" "Tjeneste") (List.map choice [ "gateway", "checkout", "payments", "search", "catalog", "auth", "notifications", "reports" ]) .service
    , Rule.choiceField "level" (t "Level" "Nivå") (List.map choice [ "debug", "info", "warn", "error", "fatal" ]) .level
    , Rule.textField "host" (t "Host" "Vert") .host
    , Rule.textField "message" (t "Message" "Melding") .message
    , Rule.textField "trace_id" (t "Trace id" "Sporings-id") .traceId
    , Rule.numberField "status" (t "HTTP status" "HTTP-status") (.status >> toFloat >> Just)
    , Rule.numberField "duration" (t "Duration (ms)" "Varighet (ms)") (.durationMs >> toFloat >> Just)
    ]


choice : String -> Rule.Choice
choice value =
    { value = value, label = value }


columns : Context -> List (Table.Column LogRow Msg)
columns ctx =
    let
        t =
            tr ctx.settings
    in
    [ Table.text (Table.columnId "time") (t "Time" "Tid") (.time >> Session.timeText) [ Table.width 190 ]
    , Table.badge (Table.columnId "level") (t "Level" "Nivå") (\r -> ( Session.levelTone r.level, r.level )) [ Table.width 90 ]
    , Table.text (Table.columnId "service") (t "Service" "Tjeneste") .service [ Table.width 130 ]
    , Table.text (Table.columnId "host") (t "Host" "Vert") .host [ Table.width 200, Table.unsortable ]
    , Table.text (Table.columnId "message") (t "Message" "Melding") .message [ Table.minWidth 320, Table.unsortable ]
    , Table.int (Table.columnId "status") "Status" .status [ Table.width 80, Table.unsortable ]
    , Table.int (Table.columnId "duration") "ms" .durationMs [ Table.width 80, Table.unsortable ]
    ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            tr ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (t "Log explorer" "Logger")
            , PageHeader.subtitle (t "Newest first. Sort by time, service or level." "Nyeste først. Sorter etter tid, tjeneste eller nivå.")
            ]
        , ServerList.viewFilterBar ListMsg [ FilterBar.fields (fields (Just ctx)), FilterBar.settings ctx.settings ] model.list
        , ServerList.viewTable ListMsg
            [ Table.columns (columns ctx)
            , Table.rowId Ids.int .id
            , Table.rowLabel (\r -> r.time ++ " " ++ r.message)
            , Table.ariaLabel (t "Log lines" "Logglinjer")
            , Table.searchable
            , Table.searchPlaceholder (t "Search messages or a trace id" "Søk i meldinger eller en sporings-id")
            , Table.onRowClick Open
            , Table.maxHeight 600
            , Table.settings ctx.settings
            ]
            model.list
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        t =
            tr ctx.settings
    in
    [ Drawer.view DrawerMsg
        [ Drawer.large, Drawer.settings ctx.settings ]
        model.drawer
        (t "Log line" "Logglinje")
        (RemoteView.view [ RemoteView.id "log-detail", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ]
            model.detail
            (\d ->
                [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                    [ DescriptionList.text (t "Time" "Tid") (Session.timeText d.line.time)
                    , DescriptionList.html (t "Level" "Nivå") (Badge.status (Session.levelTone d.line.level) d.line.level)
                    , DescriptionList.text (t "Service" "Tjeneste") d.line.service
                    , DescriptionList.text (t "Host" "Vert") d.line.host
                    , DescriptionList.text "HTTP status" (String.fromInt d.line.status)
                    , DescriptionList.text (t "Duration" "Varighet") (String.fromInt d.line.durationMs ++ " ms")
                    , DescriptionList.text (t "Trace id" "Sporings-id") (nonEmpty d.line.traceId)
                    , DescriptionList.text (t "Lines in this trace" "Linjer i sporet") (String.fromInt d.sameTrace)
                    , DescriptionList.fullWidth (DescriptionList.html (t "Message" "Melding") (Text.mono d.line.message))
                    ]
                , Text.subheading (t "Context in the same service" "Sammenheng i samme tjeneste")
                , Layout.stack [ Layout.gap 1 ]
                    (List.map (contextLine False) d.before
                        ++ contextLine True d.line
                        :: List.map (contextLine False) d.after
                    )
                ]
            )
        )
    ]


nonEmpty : String -> String
nonEmpty value =
    if String.isEmpty value then
        "–"

    else
        value


contextLine : Bool -> LogRow -> Html Msg
contextLine current row =
    let
        line =
            String.slice 11 19 row.time ++ "  " ++ String.padRight 5 ' ' row.level ++ "  " ++ row.message
    in
    if current then
        Text.strong line

    else
        Text.mono line
