module Page.Issues exposing
    ( Model
    , Msg
    , init
    , overlays
    , update
    , view
    )

{-| The backlog: every issue the person may see, in a server-paged table with filters and
the bulk edit of the ticked rows.
-}

import Api exposing (Failure, Issue, Page, Project)
import Api.Issues
import Context exposing (Context, Out(..))
import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Page.BulkEdit as BulkEdit
import Ui
import Url.Builder


type Scope
    = ScopeAll
    | ScopeOpen
    | ScopeMine


type alias Model =
    { table : Table.State Int
    , issues : Remote (Page Issue)
    , projects : Remote (List Project)
    , projectFilter : Select.State String
    , typeFilter : Select.State String
    , priorityFilter : Select.State String
    , scope : Scope
    , generation : Int
    , bulk : BulkEdit.Model
    }


type Msg
    = TableMsg Table.Msg
    | IssuesReply Int (Result Failure (Page Issue))
    | ProjectsReply (Result Failure (List Project))
    | ProjectMsg (Select.Msg String)
    | TypeMsg (Select.Msg String)
    | PriorityMsg (Select.Msg String)
    | ScopeChanged Scope
    | Refresh
    | OpenBulk
    | BulkMsg BulkEdit.Msg


init : Context -> ( Model, Cmd Msg )
init ctx =
    reload ctx
        { table = Table.init "issues" |> Table.setSort [ ( Table.columnId "updated", Table.Descending ) ]
        , issues = Remote.NotAsked
        , projects = Remote.Loading
        , projectFilter = Select.init "filter-project"
        , typeFilter = Select.init "filter-type"
        , priorityFilter = Select.init "filter-priority"
        , scope = ScopeAll
        , generation = 0
        , bulk = BulkEdit.init (ctx.keySeed ++ "-bulk-")
        }
        |> (\( model, cmd ) -> ( model, Cmd.batch [ cmd, Api.get "projects" Api.projectsDecoder ProjectsReply ] ))


path : Model -> String
path model =
    let
        query =
            Table.query model.table

        sort =
            List.head query.sort
                |> Maybe.withDefault ( Table.columnId "updated", Table.Descending )
                |> (\( column, direction ) -> ( Table.columnName column, direction == Table.Ascending ))

        optional name value =
            Maybe.map (Url.Builder.string name) value
    in
    Api.Issues.listPath
        { sort = Just sort, page = query.page, pageSize = query.pageSize, search = query.search }
        (List.filterMap identity
            [ optional "project" (Select.value model.projectFilter)
            , optional "type" (Select.value model.typeFilter)
            , optional "priority" (Select.value model.priorityFilter)
            ]
            ++ Api.Issues.scopeParams { open = model.scope /= ScopeAll, mine = model.scope == ScopeMine }
        )


reload : Context -> Model -> ( Model, Cmd Msg )
reload _ model =
    let
        generation =
            model.generation + 1
    in
    ( { model | generation = generation, issues = Remote.refresh model.issues }
    , Api.get (path model) Api.issuePageDecoder (IssuesReply generation)
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                ( next, request ) =
                    if Table.query table /= Table.query model.table then
                        reload ctx { model | table = table }

                    else
                        ( { model | table = table }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ], [] )

        IssuesReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                ( { model | issues = Remote.settle model.issues (Result.mapError Api.toProblem result) }, Cmd.none, endedBy result )

        ProjectsReply result ->
            ( { model | projects = Remote.settle model.projects (Result.mapError Api.toProblem result) }, Cmd.none, endedBy result )

        ProjectMsg inner ->
            filterChanged ctx ProjectMsg inner model.projectFilter (\s m -> { m | projectFilter = s }) model

        TypeMsg inner ->
            filterChanged ctx TypeMsg inner model.typeFilter (\s m -> { m | typeFilter = s }) model

        PriorityMsg inner ->
            filterChanged ctx PriorityMsg inner model.priorityFilter (\s m -> { m | priorityFilter = s }) model

        ScopeChanged scope ->
            withOuts (reload ctx { model | scope = scope, table = Table.setPage 1 model.table })

        Refresh ->
            withOuts (reload ctx model)

        OpenBulk ->
            case Table.selection Ids.int model.table of
                Table.AllMatching _ ->
                    -- Cross-page edits belong on the backend; here only the ticked rows of the page change.
                    ( { model | table = Table.dropAllMatching model.table }
                    , Cmd.none
                    , [ Notify (Copy.bulkSelectSelected (Settings.locale ctx.settings)) ]
                    )

                Table.Selected [] ->
                    ( model, Cmd.none, [] )

                Table.Selected ids ->
                    let
                        ( bulk, cmd ) =
                            BulkEdit.open "bulk-open" ids model.bulk
                    in
                    ( { model | bulk = bulk }, Cmd.map BulkMsg cmd, [] )

        BulkMsg inner ->
            let
                ( bulk, cmd, event ) =
                    BulkEdit.update inner model.bulk

                moved =
                    { model | bulk = bulk }
            in
            case event of
                Just (BulkEdit.Applied count) ->
                    let
                        ( reloaded, request ) =
                            reload ctx { moved | table = Table.clearSelection moved.table }
                    in
                    ( reloaded
                    , Cmd.batch [ Cmd.map BulkMsg cmd, request ]
                    , [ Notify (Copy.bulkDone (Settings.locale ctx.settings) count) ]
                    )

                Just BulkEdit.Expired ->
                    ( moved, Cmd.map BulkMsg cmd, [ SessionEnded ] )

                Nothing ->
                    ( moved, Cmd.map BulkMsg cmd, [] )


withOuts : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
withOuts ( model, cmd ) =
    ( model, cmd, [] )


{-| A 401 inside a list answer ends the session; it is checked before the list takes the answer.
-}
endedBy : Result Failure a -> List Out
endedBy result =
    case result of
        Err failure ->
            if failure.status == 401 then
                [ SessionEnded ]

            else
                []

        Ok _ ->
            []


filterChanged :
    Context
    -> (Select.Msg String -> Msg)
    -> Select.Msg String
    -> Select.State String
    -> (Select.State String -> Model -> Model)
    -> Model
    -> ( Model, Cmd Msg, List Out )
filterChanged ctx toMsg inner state set model =
    let
        ( next, cmd ) =
            Select.update inner state

        moved =
            set next model
    in
    if Select.value next /= Select.value state then
        let
            ( reloaded, request ) =
                reload ctx { moved | table = Table.setPage 1 moved.table }
        in
        ( reloaded, Cmd.batch [ Cmd.map toMsg cmd, request ], [] )

    else
        ( moved, Cmd.map toMsg cmd, [] )


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ BulkEdit.overlay ctx model.bulk |> Overlay.map BulkMsg ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        projectOptions =
            Remote.toMaybe model.projects
                |> Maybe.withDefault []
                |> List.map (\p -> Select.option p.key (p.key ++ " · " ++ p.name))
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.backlog l)
            , PageHeader.subtitle (Copy.backlogHint l)
            , PageHeader.actions
                (if ctx.can "issue.create" then
                    [ Button.view [ Button.primary, Button.id "new-issue", Button.href (Link.internal "/issues/new"), Button.settings ctx.settings ] (Copy.newIssue l) ]

                 else
                    []
                )
            ]
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
            [ SegmentedControl.view
                [ SegmentedControl.label (Copy.scope l)
                , SegmentedControl.options
                    [ SegmentedControl.option ScopeAll (Copy.filterAll l)
                    , SegmentedControl.option ScopeOpen (Copy.filterOpen l)
                    , SegmentedControl.option ScopeMine (Copy.filterMine l)
                    ]
                , SegmentedControl.selected model.scope
                , SegmentedControl.onChange ScopeChanged
                ]
            , Select.view ProjectMsg
                [ Select.label (Copy.project l)
                , Select.options projectOptions
                , Select.clearable
                , Select.placeholder (Copy.projectAll l)
                , Select.settings ctx.settings
                ]
                model.projectFilter
            , Select.view TypeMsg
                [ Select.label "Type"
                , Select.options (List.map (\t -> Select.option t (Copy.issueType l t)) [ "epic", "story", "task", "bug" ])
                , Select.clearable
                , Select.placeholder (Copy.typeAll l)
                , Select.settings ctx.settings
                ]
                model.typeFilter
            , Select.view PriorityMsg
                [ Select.label (Copy.priority l)
                , Select.options (List.map (\p -> Select.option p (Copy.priorityName l p)) [ "urgent", "high", "medium", "low" ])
                , Select.clearable
                , Select.placeholder (Copy.priorityAll l)
                , Select.settings ctx.settings
                ]
                model.priorityFilter
            ]
        , issueTable ctx model
        ]


issueTable : Context -> Model -> Html Msg
issueTable ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Table.view TableMsg
        ([ Table.rowId Ids.int .id
         , Table.rowLabel .key
         , Table.ariaLabel (Copy.backlog l)
         , Table.remote (Remote.map .items model.issues)
         , Table.server { total = Remote.toMaybe model.issues |> Maybe.map .total }
         , Table.columns
            [ Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 110, Table.cell (\i -> Link.view [ Link.settings ctx.settings ] (Link.internal ("/issues/" ++ i.key)) i.key) ]
            , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 280, Table.wrap ]
            , Table.text (Table.columnId "type") "Type" (\i -> Copy.issueType l i.issueType) [ Table.width 110, Table.unsortable ]
            , Table.status (Table.columnId "status") (Copy.status l) (\i -> ( Ui.categoryTone i.statusCategory, i.statusName )) [ Table.width 140 ]
            , Table.status (Table.columnId "priority") (Copy.priority l) (\i -> ( Ui.priorityTone i.priority, Copy.priorityName l i.priority )) [ Table.width 120 ]
            , Table.int (Table.columnId "estimate") (Copy.estimate l) .estimate [ Table.width 90, Table.alignRight ]
            , Table.text (Table.columnId "assignee") (Copy.assignee l) (\i -> Ui.assigneeText l i.assigneeName) [ Table.width 170 ]
            , Table.text (Table.columnId "updated") (Copy.updated l) (.updatedAt >> Ui.timeText ctx.settings) [ Table.width 120 ]
            ]
         , Table.searchable
         , Table.searchPlaceholder (Copy.searchIssues l)
         , Table.pageSizes [ 25, 50, 100 ]
         , Table.settings ctx.settings
         , Table.onRetry Refresh
         , Table.onRefresh Refresh
         , Table.emptyState [ EmptyState.title (Copy.noIssues l), EmptyState.settings ctx.settings ]
         ]
            ++ (if ctx.can "issue.bulk" then
                    [ Table.selectable
                    , Table.bulkActions [ Button.view [ Button.small, Button.id "bulk-open", Button.onClick OpenBulk, Button.settings ctx.settings ] (Copy.editSelected l) ]
                    ]

                else
                    []
               )
        )
        model.table
