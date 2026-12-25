module Page.Audit exposing (Model, Msg, addressChanged, enter, init, overlays, update, view)

{-| The audit log (screen 16, N13b), for an administrator and an auditor: who changed what and when,
searched, filtered, sorted and paged by the server. A row opens a drawer with the change. There is
nothing to change here, so an auditor sees the same page as an administrator.
-}

import Api.Audit as Audit exposing (Row)
import Browser.Navigation as Nav
import Context exposing (Context, Out)
import Copy.Admin as Copy
import Copy.Events
import Html exposing (Html)
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote exposing (Problem)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Text as Text
import Links
import Route
import Time


type Csv
    = NoCsv
    | Preparing
    | Ready String
    | CsvFailed


type alias Model =
    { list : ServerList.State Int Row, csv : Csv, drawer : Drawer.State, shown : Maybe Row }


type Msg
    = ListMsg (ServerList.Msg Row)
    | GotRows ServerList.Request (Result Problem (ServerList.Answer Row))
    | Refresh
    | ExportCsv
    | GotCsv (Result Problem String)
    | Open Row
    | DrawerMsg Drawer.Msg


init : Model
init =
    { list = (ServerList.setDefaultSort [ ( Table.columnId "at", Table.Descending ) ] (ServerList.init "audit" []).state).state
    , csv = NoCsv
    , drawer = Drawer.init "audit-change"
    , shown = Nothing
    }


fieldsOf : Context -> List (Rule.Field Row)
fieldsOf ctx =
    let
        l =
            Context.locale ctx

        several name label choices get =
            Rule.choiceField name label choices get |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    [ several "entity" (Copy.record l) (List.map (\key -> { value = key, label = Copy.entity l key }) Copy.entities) .entity
    , several "action" (Copy.what l) (List.map (\key -> { value = key, label = Copy.action l key }) Copy.actions) .action
    , Rule.dateField "at" (Copy.period l) (always Nothing) |> Rule.withOperators [ Rule.Between ]
    ]


enter : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
enter ctx key query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow ctx
        key
        { model | csv = NoCsv }
        (if List.isEmpty step.requests then
            ServerList.refresh step.state

         else
            step
        )


addressChanged : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
addressChanged ctx key query model =
    follow ctx key model (ServerList.fromQueryString query model.list)


follow : Context -> Nav.Key -> Model -> ServerList.Step Int Row -> ( Model, Cmd Msg )
follow ctx key model step =
    ( { model | list = step.state }
    , Cmd.batch
        [ Cmd.map ListMsg step.cmd
        , Cmd.batch (List.map (\request -> Audit.fetch ctx.zoneName (fieldsOf ctx) request (GotRows request)) step.requests)
        , if List.isEmpty step.requests then
            Cmd.none

          else
            Links.replace key
                { open = ctx.page, own = Route.AuditPage }
                (case ServerList.toQueryString step.state of
                    "" ->
                        "#/audit"

                    query ->
                        "#/audit?" ++ query
                )
        ]
    )


update : Context -> Nav.Key -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx key msg model =
    (case msg of
        ListMsg inner ->
            let
                step =
                    ServerList.update inner model.list
            in
            -- The file is of the list it was made from: a moved focus does not take it away.
            if ServerList.toQueryString step.state == ServerList.toQueryString model.list then
                follow ctx key model step

            else
                follow ctx key { model | csv = NoCsv } step

        GotRows request result ->
            follow ctx key model (ServerList.update (ServerList.got request result) model.list)

        Refresh ->
            follow ctx key model (ServerList.refresh model.list)

        ExportCsv ->
            ( { model | csv = Preparing }
            , Audit.csv ctx.zoneName (fieldsOf ctx) { query = ServerList.query model.list, rule = ServerList.rule model.list } GotCsv
            )

        GotCsv (Ok text) ->
            ( { model | csv = Ready text }, Cmd.none )

        GotCsv (Err _) ->
            ( { model | csv = CsvFailed }, Cmd.none )

        Open row ->
            Drawer.open "" model.drawer |> (\( drawer, cmd ) -> ( { model | drawer = drawer, shown = Just row }, Cmd.map DrawerMsg cmd ))

        DrawerMsg inner ->
            Drawer.update inner model.drawer |> (\( drawer, cmd ) -> ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd ))
    )
        |> (\( next, cmd ) -> ( next, cmd, [] ))



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.auditTitle l)
            , PageHeader.subtitle (Copy.auditSubtitle l)
            , PageHeader.actions
                (if List.member "export.csv" ctx.permissions then
                    [ csvControl ctx model.csv ]

                 else
                    []
                )
            ]
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsOf ctx), FilterBar.ariaLabel (Copy.filters l), FilterBar.settings ctx.settings, FilterBar.onRetry Refresh ]
            model.list
        , ServerList.viewTable ListMsg (tableAttributes ctx model) model.list
        ]


csvControl : Context -> Csv -> Html Msg
csvControl ctx csv =
    let
        l =
            Context.locale ctx

        button text =
            Button.view [ Button.id "audit-export", Button.icon Icon.download, Button.onClick ExportCsv, Button.disabled (csv == Preparing), Button.settings ctx.settings ] text
    in
    case csv of
        Ready text ->
            Link.view [ Link.icon Icon.download, Link.settings ctx.settings ] (Link.download { fileName = "audit.csv", mimeType = "text/csv", content = text }) (Copy.csvLink l)

        Preparing ->
            button (Copy.Events.csvPreparing l)

        CsvFailed ->
            button (Copy.Events.csvFailed l)

        NoCsv ->
            button (Copy.Events.exportCsv l)


tableAttributes : Context -> Model -> List (Table.Attribute Int Row Msg)
tableAttributes ctx model =
    let
        l =
            Context.locale ctx

        text name label get =
            Table.text (Table.columnId name) label get [ Table.minWidth 145 ]

        isShown row =
            Drawer.isOpen model.drawer && Maybe.map .id model.shown == Just row.id
    in
    [ Table.columns
        [ text "at" (Copy.time l) (timeText ctx)
        , text "user" (Copy.who l) whoText
        , text "action" (Copy.what l) (.action >> Copy.action l)
        , text "entity" (Copy.record l) (.entity >> Copy.entity l)
        , text "summary" (Copy.summary l) (summaryText >> Maybe.withDefault "–")
        ]
    , Table.rowId Ids.int .id
    , Table.ariaLabel (Copy.auditTitle l)
    , Table.onRowClick Open
    , Table.currentRow isShown
    , Table.searchable
    , Table.searchPlaceholder (Copy.searchAudit l)
    , Table.sortableColumns (List.map Table.columnId [ "at", "user", "action", "entity" ])
    , Table.onRetry Refresh
    , Table.emptyState [ EmptyState.icon Icon.list, EmptyState.title (Copy.noAudit l) ]
    , Table.noMatchState [ EmptyState.icon Icon.list, EmptyState.title (Copy.noAuditMatch l) ]
    , Table.settings ctx.settings
    ]


timeText : Context -> Row -> String
timeText ctx row =
    Format.dateTime (Context.locale ctx) ctx.zone (Time.millisToPosix row.atMs)


whoText : Row -> String
whoText row =
    if row.userName == "" then
        row.user

    else
        row.userName


{-| The server's own sentence, or whose record it is when there is none.
-}
summaryText : Row -> Maybe String
summaryText row =
    if row.masked then
        Nothing

    else
        List.head (List.filter (not << String.isEmpty) [ row.summary, row.entityId ])


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    case model.shown of
        Nothing ->
            []

        Just row ->
            let
                l =
                    Context.locale ctx

                side text =
                    if text == "" then
                        Nothing

                    else
                        Just text
            in
            [ Drawer.view DrawerMsg
                [ Drawer.settings ctx.settings, Drawer.subtitle (timeText ctx row) ]
                model.drawer
                (Copy.action l row.action)
                [ Layout.stack [ Layout.gap 4 ]
                    [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
                        [ DescriptionList.text (Copy.who l) (whoText row)
                        , DescriptionList.text (Copy.record l)
                            (if row.entityId == "" then
                                Copy.entity l row.entity

                             else
                                Copy.entity l row.entity ++ " · " ++ row.entityId
                            )
                        , DescriptionList.maybe (Copy.summary l) (summaryText row)
                        ]
                    , Text.heading (Copy.details l)
                    , if row.masked then
                        Text.paragraph (Copy.masked l)

                      else if List.isEmpty row.changes then
                        Text.paragraph (Copy.noChanges l)

                      else
                        Diff.viewStatic [ Diff.ariaLabel (Copy.details l), Diff.settings ctx.settings ]
                            (Diff.fields
                                (List.map
                                    (\change ->
                                        { label = Copy.field l change.field
                                        , before = side change.before |> Maybe.map (Copy.value l change.field)
                                        , after = side change.after |> Maybe.map (Copy.value l change.field)
                                        }
                                    )
                                    row.changes
                                )
                            )
                    ]
                ]
            ]
