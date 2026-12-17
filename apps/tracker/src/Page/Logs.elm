module Page.Logs exposing
    ( Event(..)
    , Model
    , Msg
    , Target(..)
    , init
    , reloadMsg
    , update
    , view
    )

{-| The audit log (administrators) and the activity feed of the workspace: two server-paged
tables over GET /audit and GET /activity.
-}

import Api exposing (Failure, Page)
import Copy
import CopyReports as Text
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Reports exposing (AuditRow, FeedRow)
import Time
import Url.Builder


{-| The live poll names a change: the table asks again and keeps its rows meanwhile.
-}
reloadMsg : Msg
reloadMsg =
    Reload


type Target
    = Audit
    | Feed


type Event
    = Expired


type alias Model =
    { target : Target
    , table : Table.State Int
    , filter : Select.State String
    , audit : Remote (Page AuditRow)
    , feed : Remote (Page FeedRow)
    , generation : Int
    }


type Msg
    = TableMsg Table.Msg
    | FilterMsg (Select.Msg String)
    | AuditReply Int (Result Failure (Page AuditRow))
    | FeedReply Int (Result Failure (Page FeedRow))
    | Reload


init : Target -> ( Model, Cmd Msg )
init target =
    load
        { target = target
        , table =
            case target of
                Audit ->
                    Table.init "audit" |> Table.setSort [ ( Table.columnId "at", Table.Descending ) ]

                Feed ->
                    Table.init "feed"
        , filter = Select.init "logs-filter"
        , audit = Remote.NotAsked
        , feed = Remote.NotAsked
        , generation = 0
        }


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
            [ Url.Builder.int "page" query.page, Url.Builder.int "pageSize" query.pageSize ]

        filter name =
            Select.value model.filter |> Maybe.map (Url.Builder.string name) |> Maybe.map List.singleton |> Maybe.withDefault []
    in
    case model.target of
        Audit ->
            ( { model | generation = generation, audit = Remote.refresh model.audit }
            , Api.get
                (Url.Builder.relative [ "audit" ]
                    (paging
                        ++ [ Url.Builder.string "sort" (Table.columnName sortColumn)
                           , Url.Builder.string "dir"
                                (if direction == Table.Ascending then
                                    "asc"

                                 else
                                    "desc"
                                )
                           ]
                        ++ filter "entity"
                        ++ (if query.search == "" then
                                []

                            else
                                [ Url.Builder.string "q" query.search ]
                           )
                    )
                )
                Reports.auditPageDecoder
                (AuditReply generation)
            )

        Feed ->
            ( { model | generation = generation, feed = Remote.refresh model.feed }
            , Api.get (Url.Builder.relative [ "activity" ] (paging ++ filter "kind")) Reports.feedPageDecoder (FeedReply generation)
            )


settle : Remote a -> Result Failure a -> Remote a
settle remote result =
    Remote.settle remote (Result.mapError Api.failureProblem result)


expiredOf : Result Failure a -> Maybe Event
expiredOf result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just Expired

            else
                Nothing

        Ok _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update msg model =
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
                ( loaded, Cmd.batch [ Cmd.map TableMsg cmd, request ], Nothing )

            else
                ( { model | table = table }, Cmd.map TableMsg cmd, Nothing )

        FilterMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.filter
            in
            if Select.value select /= Select.value model.filter then
                let
                    ( loaded, request ) =
                        load { model | filter = select, table = Table.setPage 1 model.table }
                in
                ( loaded, Cmd.batch [ Cmd.map FilterMsg cmd, request ], Nothing )

            else
                ( { model | filter = select }, Cmd.map FilterMsg cmd, Nothing )

        Reload ->
            let
                ( loaded, cmd ) =
                    load model
            in
            ( loaded, cmd, Nothing )

        AuditReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                ( { model | audit = settle model.audit result }, Cmd.none, expiredOf result )

        FeedReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                ( { model | feed = settle model.feed result }, Cmd.none, expiredOf result )


timeText : Settings -> Time.Posix -> String
timeText settings posix =
    Settings.dateTime settings posix


view : Settings -> Bool -> Model -> Html Msg
view settings isAdmin model =
    let
        l =
            Settings.locale settings
    in
    case model.target of
        Audit ->
            if isAdmin then
                Layout.stack [ Layout.gap 4 ]
                    [ PageHeader.view [ PageHeader.title (Text.auditTitle l), PageHeader.subtitle (Text.auditHint l) ]
                    , Select.view FilterMsg
                        [ Select.label (Text.entityLabel l)
                        , Select.options (List.map (\e -> Select.option e (Text.entityName l e)) [ "issue", "comment", "project", "sprint", "label", "saved_view", "members", "workflow", "preferences" ])
                        , Select.clearable
                        , Select.placeholder (Text.entityAll l)
                        , Select.settings settings
                        ]
                        model.filter
                    , auditTable settings model
                    ]

            else
                Layout.stack [ Layout.gap 4 ]
                    [ PageHeader.view [ PageHeader.title (Text.auditTitle l) ]
                    , EmptyState.view [ EmptyState.title (Text.adminOnlyTitle l), EmptyState.description (Text.adminOnlyHint l), EmptyState.settings settings ]
                    ]

        Feed ->
            Layout.stack [ Layout.gap 4 ]
                [ PageHeader.view [ PageHeader.title (Text.activityTitle l), PageHeader.subtitle (Text.activityHint l) ]
                , Select.view FilterMsg
                    [ Select.label (Text.kindLabel l)
                    , Select.options (List.map (\k -> Select.option k (Text.kindName l k)) [ "created", "changed", "commented" ])
                    , Select.clearable
                    , Select.placeholder (Text.kindAll l)
                    , Select.settings settings
                    ]
                    model.filter
                , feedTable settings model
                ]


auditTable : Settings -> Model -> Html Msg
auditTable settings model =
    let
        l =
            Settings.locale settings
    in
    Table.view TableMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel .summary
        , Table.ariaLabel (Text.auditTitle l)
        , Table.remote (Remote.map .items model.audit)
        , Table.server { total = Remote.toMaybe model.audit |> Maybe.map .total }
        , Table.columns
            [ Table.text (Table.columnId "at") (Text.whenLabel l) (.at >> timeText settings) [ Table.width 170 ]
            , Table.text (Table.columnId "user") (Text.userLabel l) .userName [ Table.width 150 ]
            , Table.text (Table.columnId "action") (Text.actionLabel l) .action [ Table.width 90 ]
            , Table.text (Table.columnId "entity") (Text.entityLabel l) (\r -> Text.entityName l r.entity) [ Table.width 130 ]
            , Table.text (Table.columnId "summary") (Copy.description l) .summary [ Table.minWidth 240, Table.wrap, Table.unsortable ]
            , Table.text (Table.columnId "path") (Text.pathLabel l) (\r -> r.method ++ " " ++ r.path) [ Table.minWidth 200, Table.wrap, Table.unsortable ]
            ]
        , Table.searchable
        , Table.searchPlaceholder (Text.searchAudit l)
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.settings settings
        , Table.onRetry Reload
        , Table.onRefresh Reload
        , Table.emptyState [ EmptyState.title (Text.noAudit l), EmptyState.settings settings ]
        ]
        model.table


feedTable : Settings -> Model -> Html Msg
feedTable settings model =
    let
        l =
            Settings.locale settings
    in
    Table.view TableMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel .issueKey
        , Table.ariaLabel (Text.activityTitle l)
        , Table.remote (Remote.map .items model.feed)
        , Table.server { total = Remote.toMaybe model.feed |> Maybe.map .total }
        , Table.columns
            [ Table.text (Table.columnId "at") (Text.whenLabel l) (.at >> timeText settings) [ Table.width 170, Table.unsortable ]
            , Table.text (Table.columnId "issue") (Copy.key l) .issueKey [ Table.width 110, Table.unsortable, Table.cell (\r -> Link.view [ Link.settings settings ] (Link.internal ("/issues/" ++ r.issueKey)) r.issueKey) ]
            , Table.text (Table.columnId "title") (Copy.title l) .issueTitle [ Table.minWidth 220, Table.wrap, Table.unsortable ]
            , Table.text (Table.columnId "change")
                (Text.kindLabel l)
                (\r -> Copy.activityLine l { actor = r.actorName, kind = r.kind, field = r.field, old = r.oldValue, new = r.newValue })
                [ Table.minWidth 300, Table.wrap, Table.unsortable ]
            ]
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.settings settings
        , Table.onRetry Reload
        , Table.onRefresh Reload
        , Table.emptyState [ EmptyState.title (Text.noFeed l), EmptyState.settings settings ]
        ]
        model.table
