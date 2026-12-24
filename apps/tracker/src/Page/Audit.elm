module Page.Audit exposing
    ( Model
    , Msg
    , init
    , overlays
    , reloadMsg
    , update
    , view
    )

{-| The audit log (administrators): a server-paged table with filters on entity, action, period
and text, a drawer for one row (the fields that changed as a diff, the raw detail as JSON) and a
CSV of the same filters.
-}

import Api exposing (Failure, Page)
import Api.Admin as Wire exposing (AuditRow)
import Context exposing (Context, Out(..))
import Copy
import Copy.Admin as Text
import CopyReports as Reports
import Html exposing (Html)
import Klar.AuditLog as AuditLog
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.JsonViewer as JsonViewer
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.TextInput as TextInput
import Url.Builder


type alias Model =
    { table : Table.State Int
    , entity : Select.State String
    , action : Select.State String
    , from : String
    , to : String
    , rows : Remote (Page AuditRow)
    , generation : Int
    , drawer : Drawer.State
    , open : Maybe AuditRow
    , json : JsonViewer.State
    }


type Msg
    = TableMsg Table.Msg
    | EntityMsg (Select.Msg String)
    | ActionMsg (Select.Msg String)
    | From String
    | To String
    | Got Int (Result Failure (Page AuditRow))
    | Reload
    | Open AuditRow
    | DrawerMsg Drawer.Msg
    | JsonMsg JsonViewer.Msg


{-| The live poll names a change: the table asks again and keeps its rows meanwhile.
-}
reloadMsg : Msg
reloadMsg =
    Reload


entities : List String
entities =
    [ "issue", "comment", "project", "sprint", "label", "saved_view", "members", "workflow", "preferences", "user", "link", "attachment", "release", "import", "report", "audit" ]


actions : List String
actions =
    [ "create", "update", "delete", "restore", "purge", "triage", "import", "export.csv", "board.override" ]


init : ( Model, Cmd Msg )
init =
    load
        { table = Table.init "audit" |> Table.setSort [ ( Table.columnId "at", Table.Descending ) ]
        , entity = Select.init "audit-entity"
        , action = Select.init "audit-action"
        , from = ""
        , to = ""
        , rows = Remote.NotAsked
        , generation = 0
        , drawer = Drawer.init "audit-drawer"
        , open = Nothing
        , json = JsonViewer.init "audit-json"
        }


isDate : String -> Bool
isDate text =
    String.length text == 10 && String.all (\c -> Char.isDigit c || c == '-') text


filterParams : Model -> List ( String, String )
filterParams model =
    let
        query =
            Table.query model.table
    in
    List.filterMap identity
        [ Select.value model.entity |> Maybe.map (Tuple.pair "entity")
        , Select.value model.action |> Maybe.map (Tuple.pair "action")
        , if isDate model.from then
            Just ( "from", model.from )

          else
            Nothing
        , if isDate model.to then
            Just ( "to", model.to )

          else
            Nothing
        , if query.search == "" then
            Nothing

          else
            Just ( "q", query.search )
        ]


load : Model -> ( Model, Cmd Msg )
load model =
    let
        generation =
            model.generation + 1

        query =
            Table.query model.table

        ( sortColumn, direction ) =
            List.head query.sort |> Maybe.withDefault ( Table.columnId "at", Table.Descending )

        paging =
            [ ( "page", String.fromInt query.page )
            , ( "pageSize", String.fromInt query.pageSize )
            , ( "sort", Table.columnName sortColumn )
            , ( "dir"
              , if direction == Table.Ascending then
                    "asc"

                else
                    "desc"
              )
            ]
    in
    ( { model | generation = generation, rows = Remote.refresh model.rows }
    , Api.get (Wire.auditPath False (paging ++ filterParams model)) Wire.auditPageDecoder (Got generation)
    )


reloadWith : Model -> ( Model, Cmd Msg )
reloadWith model =
    load { model | table = Table.setPage 1 model.table }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update _ msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            if Table.query table /= Table.query model.table then
                let
                    ( loaded, request ) =
                        load { model | table = table }
                in
                ( loaded, Cmd.batch [ Cmd.map TableMsg cmd, request ], [] )

            else
                ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        EntityMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.entity

                ( loaded, request ) =
                    if Select.value select /= Select.value model.entity then
                        reloadWith { model | entity = select }

                    else
                        ( { model | entity = select }, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map EntityMsg cmd, request ], [] )

        ActionMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.action

                ( loaded, request ) =
                    if Select.value select /= Select.value model.action then
                        reloadWith { model | action = select }

                    else
                        ( { model | action = select }, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map ActionMsg cmd, request ], [] )

        From text ->
            periodChanged { model | from = text } (isDate text || text == "")

        To text ->
            periodChanged { model | to = text } (isDate text || text == "")

        Got generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                ( { model | rows = Remote.settle model.rows (Result.mapError Api.failureProblem result) }
                , Cmd.none
                , case result of
                    Err failure ->
                        if failure.status == 401 then
                            [ SessionEnded ]

                        else
                            []

                    Ok _ ->
                        []
                )

        Reload ->
            let
                ( loaded, cmd ) =
                    load model
            in
            ( loaded, cmd, [] )

        Open row ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("audit-row-" ++ String.fromInt row.id) model.drawer
            in
            ( { model | drawer = drawer, open = Just row, json = JsonViewer.expandAll model.json }, Cmd.map DrawerMsg cmd, [] )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        JsonMsg inner ->
            let
                ( json, cmd ) =
                    JsonViewer.update inner model.json
            in
            ( { model | json = json }, Cmd.map JsonMsg cmd, [] )


periodChanged : Model -> Bool -> ( Model, Cmd Msg, List Out )
periodChanged model valid =
    if valid then
        let
            ( loaded, cmd ) =
                reloadWith model
        in
        ( loaded, cmd, [] )

    else
        ( model, Cmd.none, [] )


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Text.auditTitle l)
            , PageHeader.subtitle (Text.auditHint l)
            , PageHeader.actions
                [ Button.view
                    [ Button.secondary
                    , Button.id "audit-csv"
                    , Button.href (Link.serverFile { url = Api.basePath ++ Wire.auditPath True (filterParams model), fileName = "tracker-audit.csv" })
                    , Button.settings ctx.settings
                    ]
                    (Text.downloadCsv l)
                ]
            ]
        , Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignEnd ]
            [ Select.view EntityMsg
                [ Select.label (Reports.entityLabel l)
                , Select.options (List.map (\e -> Select.option e (entityText l e)) entities)
                , Select.clearable
                , Select.placeholder (Reports.entityAll l)
                , Select.settings ctx.settings
                ]
                model.entity
            , Select.view ActionMsg
                [ Select.label (Reports.actionLabel l)
                , Select.options (List.map (\a -> Select.option a (Text.actionName l a)) actions)
                , Select.clearable
                , Select.placeholder (Text.allLabel l)
                , Select.settings ctx.settings
                ]
                model.action
            , TextInput.view [ TextInput.label (Text.from l), TextInput.id "audit-from", TextInput.placeholder "YYYY-MM-DD", TextInput.value model.from, TextInput.onInput From, TextInput.settings ctx.settings, TextInput.maxLength 10 ]
            , TextInput.view [ TextInput.label (Text.to l), TextInput.id "audit-to", TextInput.placeholder "YYYY-MM-DD", TextInput.value model.to, TextInput.onInput To, TextInput.settings ctx.settings, TextInput.maxLength 10 ]
            ]
        , rowsTable ctx model
        ]


entityText : Locale -> String -> String
entityText l entity =
    case Text.entityName l entity of
        same ->
            if same == entity then
                Reports.entityName l entity

            else
                same


rowsTable : Context -> Model -> Html Msg
rowsTable ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Table.view TableMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel .summary
        , Table.ariaLabel (Text.auditTitle l)
        , Table.remote (Remote.map .items model.rows)
        , Table.server { total = Remote.toMaybe model.rows |> Maybe.map .total }
        , Table.onRowClick Open
        , Table.columns
            [ Table.text (Table.columnId "at") (Reports.whenLabel l) (.at >> Settings.dateTime ctx.settings) [ Table.width 170 ]
            , Table.text (Table.columnId "user") (Reports.userLabel l) .userName [ Table.width 150 ]
            , Table.text (Table.columnId "action") (Reports.actionLabel l) (.action >> Text.actionName l) [ Table.width 110 ]
            , Table.text (Table.columnId "entity") (Reports.entityLabel l) (.entity >> entityText l) [ Table.width 130 ]
            , Table.text (Table.columnId "summary") (Copy.description l) .summary [ Table.minWidth 240, Table.wrap, Table.unsortable ]
            ]
        , Table.searchable
        , Table.searchPlaceholder (Text.searchAudit l)
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.settings ctx.settings
        , Table.onRetry Reload
        , Table.onRefresh Reload
        , Table.emptyState [ EmptyState.title (Text.noAuditRows l), EmptyState.settings ctx.settings ]
        ]
        model.table


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    [ Drawer.view DrawerMsg
        [ Drawer.settings ctx.settings, Drawer.large ]
        model.drawer
        (Maybe.map .summary model.open |> Maybe.withDefault (Text.auditTitle l))
        (case model.open of
            Just row ->
                drawerBody ctx model row

            Nothing ->
                []
        )
    ]


drawerBody : Context -> Model -> AuditRow -> List (Html Msg)
drawerBody ctx model row =
    let
        l =
            Settings.locale ctx.settings

        changes =
            Wire.changesOf row.detail

        diff =
            Diff.fields (List.map (\c -> { label = c.field, before = Just c.from, after = Just c.to }) changes)
    in
    [ Layout.stack [ Layout.gap 4 ]
        [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
            [ DescriptionList.text (Text.whoLabel l) row.userName
            , DescriptionList.text (Reports.whenLabel l) (Settings.dateTime ctx.settings row.at)
            , DescriptionList.text (Text.request l) (row.method ++ " " ++ row.path)
            ]
        , AuditLog.view [ AuditLog.id "audit-entry", AuditLog.settings ctx.settings ]
            { label = Text.changesTitle l
            , ids = Ids.int
            , entries =
                Remote.Loaded
                    [ AuditLog.entry { id = row.id, actor = row.userName, action = row.summary, at = row.at }
                        |> (if List.isEmpty changes then
                                identity

                            else
                                AuditLog.withDiff diff
                           )
                    ]
            }
        , if List.isEmpty changes then
            Html.text ""

          else
            Diff.viewStatic [ Diff.ariaLabel (Text.changesTitle l), Diff.settings ctx.settings ] diff
        , JsonViewer.view JsonMsg [ JsonViewer.rootLabel (Text.rawDetail l), JsonViewer.ariaLabel (Text.rawDetail l), JsonViewer.settings ctx.settings ] model.json row.detail
        ]
    ]
