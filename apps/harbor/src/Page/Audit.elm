module Page.Audit exposing (Model, Msg, Out(..), enter, init, overlays, update, view)

{-| Screen 33, the audit log (H25): `P/audit` with search, person, type, action, origin and period
in the address, so an address is a finding one can pass on; the CSV holds what the filters show. A
row opens a drawer with the changed fields before and after. A person who may read the log but not
that type of record sees who and when, and is told that the values are left out.
-}

import Api exposing (Failure)
import Api.Admin as Admin exposing (AuditDetail, AuditFilters, AuditRow, Named)
import Context exposing (Context)
import Copy
import Copy.Admin as T
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Narrowed
import Period
import Route
import Url.Builder


type alias Model =
    { list : ServerList.State Int AuditRow
    , asked : Bool
    , filters : Remote AuditFilters
    , actor : Select.State String
    , kind : Select.State String
    , action : Select.State String
    , origin : Select.State String
    , period : DateRangePicker.State
    , drawer : Drawer.State
    , open : Maybe AuditRow
    , detail : Remote AuditDetail
    }


type Filter
    = Actor
    | Kind
    | Action
    | Origin


type Msg
    = ListMsg (ServerList.Msg AuditRow)
    | Answered ServerList.Request (Result Failure (ServerList.Answer AuditRow))
    | GotFilters (Result Failure AuditFilters)
    | FilterMsg Filter (Select.Msg String)
    | PeriodMsg DateRangePicker.Msg
    | ClearFilters
    | Opened AuditRow
    | GotDetail Int (Result Failure AuditDetail)
    | RetryDetail
    | DrawerMsg Drawer.Msg


type Out
    = Stay
    | Replace String
    | SignedOut Failure


init : Model
init =
    { list =
        (ServerList.init "audit" []).state
            |> ServerList.setParamNames [ "actor", "kind", "action", "origin", "from", "to", "record" ]
            |> ServerList.setDefaultSort [ ( Table.columnId "at", Table.Descending ) ]
            |> .state
    , asked = False
    , filters = Remote.NotAsked
    , actor = Select.init "audit-actor"
    , kind = Select.init "audit-kind"
    , action = Select.init "audit-action"
    , origin = Select.init "audit-origin"
    , period = DateRangePicker.init "audit-period"
    , drawer = Drawer.init "audit-drawer"
    , open = Nothing
    , detail = Remote.NotAsked
    }


enter : (String -> String) -> String -> Model -> ( Model, Cmd Msg, Out )
enter scope query model =
    let
        step =
            ServerList.fromQueryString query model.list

        ( next, cmd, out ) =
            follow scope
                model
                (if List.isEmpty step.requests && not model.asked then
                    ServerList.refresh step.state

                 else
                    step
                )
    in
    ( { next | filters = Remote.refresh model.filters }, Cmd.batch [ cmd, Api.get (scope "audit-filters") Admin.auditFiltersDecoder GotFilters ], out )


update : (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update scope msg model =
    case msg of
        ListMsg inner ->
            follow scope model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    ended failure (follow scope model (ServerList.update (ServerList.got request (Err (Api.failureProblem failure))) model.list))

                Ok answer ->
                    follow scope model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        GotFilters result ->
            case result of
                Ok filters ->
                    ( { model | filters = Remote.Loaded filters }, Cmd.none, Stay )

                Err failure ->
                    ended failure ( { model | filters = Remote.settle model.filters (Err (Api.failureProblem failure)) }, Cmd.none, Stay )

        FilterMsg filter inner ->
            let
                before =
                    selectOf filter model

                ( after, cmd ) =
                    Select.update inner before

                next =
                    putSelect filter after model
            in
            if Select.value after == Select.value before then
                ( next, Cmd.map (FilterMsg filter) cmd, Stay )

            else
                follow scope next (set [ ( filterName filter, Maybe.withDefault "" (Select.value after) ) ] next.list)
                    |> (\( m, c, out ) -> ( m, Cmd.batch [ c, Cmd.map (FilterMsg filter) cmd ], out ))

        PeriodMsg inner ->
            let
                ( period, cmd ) =
                    DateRangePicker.update inner model.period

                next =
                    { model | period = period }
            in
            case Period.changed model.period period of
                Nothing ->
                    ( next, Cmd.map PeriodMsg cmd, Stay )

                Just value ->
                    let
                        iso read =
                            value |> Maybe.map (read >> Date.toIso) |> Maybe.withDefault ""
                    in
                    follow scope next (set [ ( "from", iso Tuple.first ), ( "to", iso Tuple.second ) ] next.list)
                        |> (\( m, c, out ) -> ( m, Cmd.batch [ c, Cmd.map PeriodMsg cmd ], out ))

        ClearFilters ->
            follow scope model (ServerList.fromQueryString "" model.list)

        Opened row ->
            Drawer.open "" model.drawer
                |> (\( drawer, cmd ) -> ( { model | drawer = drawer, open = Just row, detail = Remote.Loading }, Cmd.batch [ Cmd.map DrawerMsg cmd, load scope row ], Stay ))

        GotDetail id result ->
            if Maybe.map .id model.open /= Just id then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Ok detail ->
                        ( { model | detail = Remote.Loaded detail }, Cmd.none, Stay )

                    Err failure ->
                        ended failure ( { model | detail = Remote.settle model.detail (Err (Api.failureProblem failure)) }, Cmd.none, Stay )

        RetryDetail ->
            ( { model | detail = Remote.refresh model.detail }, model.open |> Maybe.map (load scope) |> Maybe.withDefault Cmd.none, Stay )

        DrawerMsg inner ->
            Drawer.update inner model.drawer |> (\( drawer, cmd ) -> ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, Stay ))


load : (String -> String) -> AuditRow -> Cmd Msg
load scope row =
    Api.get (scope ("audit-entries/" ++ String.fromInt row.id)) Admin.auditDetailDecoder (GotDetail row.id)


ended : Failure -> ( Model, Cmd Msg, Out ) -> ( Model, Cmd Msg, Out )
ended failure ( model, cmd, out ) =
    ( model
    , cmd
    , if failure.status == 401 then
        SignedOut failure

      else
        out
    )


filterName : Filter -> String
filterName filter =
    case filter of
        Actor ->
            "actor"

        Kind ->
            "kind"

        Action ->
            "action"

        Origin ->
            "origin"


selectOf : Filter -> Model -> Select.State String
selectOf filter model =
    case filter of
        Actor ->
            model.actor

        Kind ->
            model.kind

        Action ->
            model.action

        Origin ->
            model.origin


putSelect : Filter -> Select.State String -> Model -> Model
putSelect filter state model =
    case filter of
        Actor ->
            { model | actor = state }

        Kind ->
            { model | kind = state }

        Action ->
            { model | action = state }

        Origin ->
            { model | origin = state }


set : List ( String, String ) -> ServerList.State Int AuditRow -> ServerList.Step Int AuditRow
set values list =
    ServerList.setParams (values ++ List.filter (\( name, _ ) -> not (List.any (\( n, _ ) -> n == name) values)) (ServerList.params list)) list


follow : (String -> String) -> Model -> ServerList.Step Int AuditRow -> ( Model, Cmd Msg, Out )
follow scope model step =
    let
        params =
            ServerList.params step.state

        shown =
            List.foldl
                (\filter -> \m -> putSelect filter (Select.setValue (param (filterName filter) params) (selectOf filter m)) m)
                { model | list = step.state, asked = model.asked || not (List.isEmpty step.requests) }
                [ Actor, Kind, Action, Origin ]
    in
    ( { shown
        | period =
            Period.settle (Maybe.map2 Tuple.pair (param "from" params |> Maybe.andThen Date.fromIso) (param "to" params |> Maybe.andThen Date.fromIso)) model.period
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map (\request -> Api.get (scope (requestPath request)) Admin.auditPageDecoder (Answered request)) step.requests
        )
    , if List.isEmpty step.requests then
        Stay

      else
        Replace (ServerList.toQueryString step.state)
    )


param : String -> List ( String, String ) -> Maybe String
param name params =
    params |> List.filter (\( n, v ) -> n == name && v /= "") |> List.head |> Maybe.map Tuple.second


requestPath : ServerList.Request -> String
requestPath request =
    Api.listUrl "audit" request.query
        ++ (case Narrowed.parameters request.params of
                [] ->
                    ""

                own ->
                    "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)
           )


exportPath : Model -> String
exportPath model =
    Url.Builder.relative [ "audit", "export.csv" ] (Url.Builder.string "q" (ServerList.query model.list).search :: Narrowed.parameters (ServerList.params model.list))


view : Context -> (String -> String) -> Model -> Html Msg
view ctx scope model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        named read =
            Remote.map (read >> List.map (\n -> Select.option n.id n.name)) model.filters

        filter which label placeholder options =
            Select.view (FilterMsg which)
                [ Select.label label, Select.placeholder placeholder, Select.remote options, Select.clearable, Select.settings settings ]
                (selectOf which model)

        kinds : AuditFilters -> List Named
        kinds =
            .kinds >> List.map (\k -> { k | name = Copy.kind locale k.id })
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.auditLog locale)
            , PageHeader.subtitle (T.auditIntro locale)
            , PageHeader.actions
                (if ctx.can "export.csv" then
                    [ Button.view [ Button.secondary, Button.icon Icon.download, Button.id "audit-export", Button.newTab, Button.href (Link.internal ("/api/v1/" ++ scope (exportPath model))), Button.settings settings ] (T.exportCsv locale) ]

                 else
                    []
                )
            ]
        , Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
            [ filter Actor (T.person locale) (T.anyone locale) (named .actors)
            , filter Kind (T.kind locale) (T.anyKind locale) (named kinds)
            , filter Action (T.action locale) (T.anyAction locale) (named .actions)
            , filter Origin (T.origin locale) (T.anyOrigin locale) (Remote.Loaded (List.map (\o -> Select.option o (T.originName locale o)) [ "human", "system" ]))
            , DateRangePicker.view PeriodMsg [ DateRangePicker.label (T.period locale), DateRangePicker.settings settings ] model.period
            ]
        , ServerList.viewTable ListMsg
            [ Table.ariaLabel (Copy.auditLog locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "at") (T.time locale) (time ctx) [ Table.width 145 ]
                , Table.text (Table.columnId "actor") (T.person locale) .actorName [ Table.width 110 ]
                , Table.text (Table.columnId "action") (T.action locale) .actionLabel [ Table.width 215 ]
                , Table.text (Table.columnId "kind") (T.kind locale) (.kind >> Copy.kind locale) [ Table.width 150 ]
                , Table.text (Table.columnId "number") (T.record locale) .number [ Table.width 115 ]
                , Table.text (Table.columnId "summary") (T.summary locale) .summary [ Table.unsortable, Table.minWidth 220 ]
                ]
            , Table.rowId Ids.int .id
            , Table.rowLabel (\r -> r.actorName ++ ", " ++ r.actionLabel ++ " " ++ r.number)
            , Table.onRowClick Opened
            , Table.searchable
            , Table.searchPlaceholder (T.searchAudit locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.emptyState
                [ EmptyState.title (T.noEntries locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "audit-clear", Button.onClick ClearFilters, Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]


time : Context -> AuditRow -> String
time ctx row =
    Date.posixFromIso row.at |> Maybe.map (Settings.dateTime ctx.settings) |> Maybe.withDefault row.at


overlays : Context -> (String -> String -> String) -> Model -> List (Overlay.Overlay Msg)
overlays ctx href model =
    let
        subtitle row =
            String.join " " (List.filter ((/=) "") [ Copy.kind ctx.locale row.kind, row.number ])

        -- A sign-in or a change of person is about no record, so there is nothing to open.
        footer row =
            if row.record == "" || not (List.member row.kind Route.kinds) then
                []

            else
                [ Drawer.footer
                    [ Button.view [ Button.secondary, Button.id "audit-open-record", Button.href (Link.internal (href row.kind row.record)), Button.settings ctx.settings ] (T.openRecord ctx.locale) ]
                ]
    in
    -- Always in the list: the closed drawer is what remembers the row that gets the focus back.
    [ Drawer.view DrawerMsg
        (Drawer.settings ctx.settings
            :: Drawer.subtitle (model.open |> Maybe.map subtitle |> Maybe.withDefault "")
            :: (model.open |> Maybe.map footer |> Maybe.withDefault [])
        )
        model.drawer
        (model.open |> Maybe.map .actionLabel |> Maybe.withDefault "")
        (model.open |> Maybe.map (\row -> [ entryView ctx model.detail row ]) |> Maybe.withDefault [])
    ]


entryView : Context -> Remote AuditDetail -> AuditRow -> Html Msg
entryView ctx detail row =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 5 ]
        [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
            (DescriptionList.text (T.actorLabel locale) row.actorName
                :: DescriptionList.text (T.time locale) (time ctx row)
                :: DescriptionList.text (T.origin locale) (T.originName locale row.origin)
                :: (if row.summary == "" then
                        []

                    else
                        [ DescriptionList.text (T.summary locale) row.summary ]
                   )
            )
        , Text.heading (T.changes locale)
        , Layout.stack []
            (RemoteView.view [ RemoteView.id "audit-entry", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ]
                detail
                (\entry ->
                    [ if entry.hidden then
                        Alert.view [ Alert.tone Theme.Info, Alert.settings ctx.settings ] (T.hiddenChanges locale)

                      else if List.isEmpty entry.changes then
                        Text.paragraph (T.noChanges locale)

                      else
                        Diff.viewStatic [ Diff.ariaLabel (T.changes locale), Diff.settings ctx.settings ]
                            (Diff.fields (List.map (\c -> { label = T.fieldName locale c.field, before = c.from, after = c.to }) entry.changes))
                    ]
                )
            )
        ]
