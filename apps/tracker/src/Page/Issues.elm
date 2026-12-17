module Page.Issues exposing
    ( addressChanged
    , init
    , initFor
    , overlays
    , refreshMsg
    , shortcutHints
    , subscriptions
    , undoMsg
    , update
    , view
    , viewWith
    , visibleKeys
    )

{-| All issues: a `ServerList` with the filter bar, the totals line of the same filters and
the bulk edit of the ticked rows. The list is in the address; the filters are the server's
one-parameter-per-field filters (`Api.Issues.ruleParams`).
-}

import Api exposing (Failure, Issue, Page, Project, ProjectDetail, Sprint, User)
import Api.Bulk as Bulk
import Api.Issues exposing (Summary)
import Api.Views as Views
import Context exposing (Context, Out(..))
import Copy
import Copy.Bulk as TextB
import Copy.IssueForm as CopyForm
import Copy.Issues as Text
import Copy.Views as CopyViews
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule exposing (Operator(..))
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Table as Table
import Klar.Tag as Tag
import Klar.Text as KText
import Klar.Theme as Theme
import Klar.Toast as Toast
import Page.BulkEdit as BulkEdit
import Page.IssueFields as Fields
import Page.Issues.Types as Types exposing (Kind(..), Model, Msg(..), Undo(..), fieldsFor, hiddenFields, listId, listParams, openingOf, pageShortcuts, presetOf, scopeOf, toastWith, today)
import Route exposing (MyTab(..), Route(..))
import Ui
import Url.Builder


addressChanged : String -> Msg
addressChanged =
    AddressChanged


{-| The keys of the rows on the screen, in order: the issue page's `[` and `]` walk them (`ListContext`).
-}
visibleKeys : Model -> List String
visibleKeys model =
    ServerList.rows model.list |> Remote.toMaybe |> Maybe.map (List.map .key) |> Maybe.withDefault []


init : Context -> ( Model, Cmd Msg, List Out )
init =
    initFor AllIssues


initFor : Kind -> Context -> ( Model, Cmd Msg, List Out )
initFor kind ctx =
    let
        first =
            ServerList.init (listId kind) []

        -- The server's own order, newest change first, shown on the column and kept out of the address.
        named =
            ServerList.setParamNames [ "parent" ] first.state
                |> ServerList.setDefaultSort [ ( Table.columnId "updated", Table.Descending ) ]
                |> .state

        model =
            { kind = kind
            , viewRecords = []
            , views = Remote.Loading
            , viewSeq = 0
            , list = named
            , projects = Remote.Loading
            , users = []
            , details = Dict.empty
            , sprints = Dict.empty
            , asked = []
            , summary = Remote.NotAsked
            , summaryGeneration = 0
            , bulk = BulkEdit.init (ctx.keySeed ++ "-bulk-")
            , toasts = Toast.init (listId kind ++ "-toasts")
            , undo = Nothing
            , shortcuts = Shortcut.init
            , seq = 0
            }

        ( next, cmd, outs ) =
            follow ctx model (ServerList.fromQueryString ctx.query named)
    in
    ( next
    , Cmd.batch
        [ cmd
        , Api.get "projects" Api.projectsDecoder ProjectsReply
        , Api.get "users" Api.usersDecoder UsersReply
        , Api.get (Views.listPath (scopeOf kind)) Views.listDecoder ViewsReply
        ]
    , outs
    )



-- STEPS


{-| The one place that turns what the list asks for into commands: the rows, the totals of the
same filters, the address, and the data of the one project the filters name.
-}
follow : Context -> Model -> ServerList.Step Int Issue -> ( Model, Cmd Msg, List Out )
follow ctx model0 step =
    let
        ( model, cmd, outs ) =
            followRequests ctx model0 step
    in
    case step.save of
        Just views ->
            -- The person saved, renamed, shared or deleted a view: send each change, then read them again.
            let
                changes =
                    SavedViews.changes (ServerList.savedViews model0.list) views

                base =
                    ctx.keySeed ++ "views" ++ String.fromInt model.viewSeq
            in
            ( { model | viewSeq = model.viewSeq + 1 }
            , Cmd.batch
                (cmd :: List.map (\change -> Views.applyChange base (scopeOf model.kind) model.viewRecords change ViewSaved) changes)
            , outs
            )

        Nothing ->
            ( model, cmd, outs )


followRequests : Context -> Model -> ServerList.Step Int Issue -> ( Model, Cmd Msg, List Out )
followRequests ctx model0 step =
    let
        model1 =
            { model0 | list = step.state }

        fields =
            fieldsFor ctx model1

        rule =
            ServerList.rule step.state

        project =
            Fields.singleProject fields rule
    in
    if project == Nothing && Fields.hasScoped rule then
        -- Status, sprint and label belong to one project: with none or two, their conditions go.
        followRequests ctx model1 (ServerList.setRule (Fields.withoutScoped rule) step.state)

    else
        let
            ( model2, fetches ) =
                List.foldl
                    (\request ( m, cmds ) ->
                        let
                            ruleParts =
                                Api.Issues.ruleParams (today ctx) fields request.rule ++ presetOf m.kind

                            generation =
                                m.summaryGeneration + 1
                        in
                        ( { m | summaryGeneration = generation, summary = Remote.refresh m.summary }
                        , Api.get (Api.Issues.requestPath ruleParts request) Api.issuePageDecoder (Got request)
                            :: Api.get (Api.Issues.summaryPath ruleParts request) Api.Issues.summaryDecoder (SummaryReply generation)
                            :: cmds
                        )
                    )
                    ( model1, [] )
                    step.requests

            ( model3, scopedCmd ) =
                ensureScoped model2
        in
        ( model3
        , Cmd.batch (Cmd.map ListMsg step.cmd :: scopedCmd :: fetches)
        , if List.isEmpty step.requests then
            []

          else
            [ ReplaceQuery (ServerList.toQueryString step.state) ]
        )


{-| Ask for the statuses, labels and sprints of the one project the filters name, once.
-}
ensureScoped : Model -> ( Model, Cmd Msg )
ensureScoped model =
    let
        projects =
            Remote.toMaybe model.projects |> Maybe.withDefault []

        keys =
            Rule.valuesOf [ Rule.bareField "project" "" (Rule.choiceKind (List.map (\p -> Fields.choice p.key p.key) projects)) ] "project" (ServerList.rule model.list)
    in
    case keys of
        Just [ key ] ->
            case ( List.filter (\p -> p.key == key) projects, List.member key model.asked ) of
                ( project :: _, False ) ->
                    ( { model | asked = key :: model.asked }
                    , Cmd.batch
                        [ Api.get ("projects/" ++ String.fromInt project.id) Api.projectDetailDecoder (DetailReply key)
                        , Api.get ("sprints?project=" ++ key ++ "&pageSize=100") Api.sprintPageDecoder (SprintsReply key)
                        ]
                    )

                _ ->
                    ( model, Cmd.none )

        _ ->
            ( model, Cmd.none )


refreshed : Context -> Model -> ( Model, Cmd Msg, List Out )
refreshed ctx model =
    follow ctx model (ServerList.refresh model.list)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        Refresh ->
            refreshed ctx model

        AddressChanged query ->
            follow ctx model (ServerList.fromQueryString query model.list)

        Got request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        deliver ctx model request (Err (Api.toProblem failure))

                Ok page ->
                    deliver ctx model request (Ok { rows = page.items, total = Just page.total })

        SummaryReply generation result ->
            if generation /= model.summaryGeneration then
                ( model, Cmd.none, [] )

            else
                ( { model | summary = Remote.settle model.summary (Result.mapError Api.toProblem result) }, Cmd.none, endedBy result )

        ProjectsReply result ->
            let
                ( next, cmd ) =
                    ensureScoped { model | projects = Remote.settle model.projects (Result.mapError Api.toProblem result) }
            in
            ( next, cmd, endedBy result )

        UsersReply result ->
            ( { model | users = Result.withDefault [] result }, Cmd.none, endedBy result )

        DetailReply key result ->
            case result of
                Ok detail ->
                    scopedArrived ctx { model | details = Dict.insert key detail model.details }

                Err failure ->
                    ( model, Cmd.none, endedBy (Err failure) )

        SprintsReply key result ->
            case result of
                Ok page ->
                    scopedArrived ctx { model | sprints = Dict.insert key page.items model.sprints }

                Err failure ->
                    ( model, Cmd.none, endedBy (Err failure) )

        OpenBulk field ->
            case ServerList.target Ids.int model.list |> Maybe.andThen (openingOf ctx model field) of
                Just opening ->
                    let
                        ( bulk, cmd ) =
                            BulkEdit.open "bulk-open" opening model.bulk
                    in
                    ( { model | bulk = bulk }, Cmd.map BulkMsg cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        BulkMsg inner ->
            let
                ( bulk, cmd, event ) =
                    BulkEdit.update inner model.bulk

                moved =
                    { model | bulk = bulk }
            in
            case event of
                Just (BulkEdit.Done applied) ->
                    let
                        ( reloaded, request, outs ) =
                            refreshed ctx moved

                        l =
                            Settings.locale ctx.settings

                        ( toasts, toastCmd ) =
                            Toast.push
                                (toastWith ctx
                                    "undo"
                                    (if applied.deleted then
                                        TextB.deletedMany l applied.changed applied.skipped

                                     else
                                        TextB.changedAndSkipped l applied.changed applied.skipped
                                    )
                                    (if applied.operation > 0 then
                                        Just (TextB.undo l)

                                     else
                                        Nothing
                                    )
                                )
                                reloaded.toasts
                    in
                    ( { reloaded
                        | toasts = toasts
                        , undo =
                            if applied.operation > 0 then
                                Just (UndoBulk applied.operation)

                            else
                                reloaded.undo
                      }
                    , Cmd.batch [ Cmd.map BulkMsg cmd, request, Cmd.map ToastMsg toastCmd ]
                    , outs
                    )

                Just BulkEdit.Expired ->
                    ( moved, Cmd.map BulkMsg cmd, [ SessionEnded ] )

                Nothing ->
                    ( moved, Cmd.map BulkMsg cmd, [] )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd, [] )

        ShortcutMsg inner ->
            let
                ( shortcuts, fired ) =
                    Shortcut.update (pageShortcuts (Settings.locale ctx.settings)) inner model.shortcuts

                moved =
                    { model | shortcuts = shortcuts }
            in
            case ( fired, ctx.can "issue.bulk" ) of
                ( Just next, True ) ->
                    update ctx next moved

                _ ->
                    ( moved, Cmd.none, [] )

        UndoNow ->
            case model.undo of
                Just (UndoBulk operation) ->
                    ( { model | undo = Nothing, seq = model.seq + 1, toasts = Toast.dismiss "undo" model.toasts }
                    , Bulk.undo (ctx.keySeed ++ "undo-" ++ String.fromInt model.seq) operation UndoneBulk
                    , []
                    )

                Just (UndoDelete id _) ->
                    ( { model | undo = Nothing, seq = model.seq + 1, toasts = Toast.dismiss "undo" model.toasts }
                    , Bulk.restoreIssue id (ctx.keySeed ++ "restore-" ++ String.fromInt model.seq) Restored
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        UndoneBulk (Ok undone) ->
            let
                l =
                    Settings.locale ctx.settings

                ( reloaded, request, outs ) =
                    refreshed ctx model

                ( toasts, toastCmd ) =
                    Toast.push (toastWith ctx "undone" (TextB.undone l undone.undone (List.sum (List.map .count undone.skipped))) Nothing) reloaded.toasts
            in
            ( { reloaded | toasts = toasts }, Cmd.batch [ request, Cmd.map ToastMsg toastCmd ], outs )

        UndoneBulk (Err failure) ->
            undoFailed ctx model failure

        Restored (Ok _) ->
            let
                ( reloaded, request, outs ) =
                    refreshed ctx model
            in
            ( reloaded, request, outs )

        Restored (Err failure) ->
            undoFailed ctx model failure

        DeleteIssue issue ->
            ( { model | seq = model.seq + 1 }
            , Bulk.deleteIssue issue.id (ctx.keySeed ++ "delete-" ++ issue.key ++ String.fromInt model.seq) (Deleted issue)
            , []
            )

        Deleted issue (Ok ()) ->
            let
                l =
                    Settings.locale ctx.settings

                ( reloaded, request, outs ) =
                    refreshed ctx model

                ( toasts, toastCmd ) =
                    Toast.push (toastWith ctx "undo" (TextB.deletedToast l issue.key) (Just (TextB.undo l))) reloaded.toasts
            in
            ( { reloaded | toasts = toasts, undo = Just (UndoDelete issue.id issue.key) }
            , Cmd.batch [ request, Cmd.map ToastMsg toastCmd ]
            , outs
            )

        Deleted _ (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( model, Cmd.none, [ Notify failure.message ] )

        OpenIssue issue ->
            ( model, Cmd.none, [ Go (IssueRoute issue.key) ] )

        AssignMe issue ->
            ( model
            , Api.Issues.assignTo issue.id issue.version ctx.me (ctx.keySeed ++ "assign-" ++ issue.key ++ "-" ++ String.fromInt issue.version) Assigned
            , []
            )

        Assigned (Ok detail) ->
            ( { model
                | list =
                    ServerList.mapRows
                        (\row ->
                            if row.id == detail.issue.id then
                                detail.issue

                            else
                                row
                        )
                        model.list
              }
            , Cmd.none
            , [ Notify (Text.assignedTo (Settings.locale ctx.settings) detail.issue.key) ]
            )

        Assigned (Err failure) ->
            ( model
            , Cmd.none
            , if failure.status == 401 then
                [ SessionEnded ]

              else
                [ Notify failure.message ]
            )

        ClearParent ->
            follow ctx model (ServerList.setParams [] model.list)

        ViewsReply result ->
            case result of
                Ok records ->
                    let
                        step =
                            ServerList.setViews (List.map (Views.toSaved ctx.me) records) model.list

                        ( next, cmd, outs ) =
                            follow ctx { model | viewRecords = records, views = Remote.settle model.views (Ok records) } { step | save = Nothing }
                    in
                    ( next, cmd, outs )

                Err failure ->
                    ( { model | views = Remote.settle model.views (Err (Api.toProblem failure)) }, Cmd.none, endedBy result )

        ViewSaved result ->
            case result of
                Ok () ->
                    ( { model | views = Remote.refresh model.views }
                    , Api.get (Views.listPath (scopeOf model.kind)) Views.listDecoder ViewsReply
                    , [ RefreshViews ]
                    )

                Err failure ->
                    -- A refused change (a name taken, a view someone else owns): say why and show the server's views.
                    ( { model | views = Remote.refresh model.views }
                    , Api.get (Views.listPath (scopeOf model.kind)) Views.listDecoder ViewsReply
                    , if failure.status == 401 then
                        [ SessionEnded ]

                      else
                        [ Notify failure.message ]
                    )

        ReloadViews ->
            ( { model | views = Remote.refresh model.views }, Api.get (Views.listPath (scopeOf model.kind)) Views.listDecoder ViewsReply, [] )


{-| A list answer: a 401 was checked before this, so what is left is the list's to show.
-}
deliver : Context -> Model -> ServerList.Request -> Result Remote.Problem (ServerList.Answer Issue) -> ( Model, Cmd Msg, List Out )
deliver ctx model request answer =
    follow ctx model (ServerList.update (ServerList.got request answer) model.list)


{-| The data of the one project came: the first request went without its conditions, so ask again.
-}
scopedArrived : Context -> Model -> ( Model, Cmd Msg, List Out )
scopedArrived ctx model =
    if Fields.hasScoped (ServerList.rule model.list) then
        refreshed ctx model

    else
        ( model, Cmd.none, [] )


{-| A 401 inside an answer ends the session; it is checked before the list takes the answer.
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


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ BulkEdit.overlay ctx model.bulk |> Overlay.map BulkMsg
    , Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts
    ]


undoFailed : Context -> Model -> Failure -> ( Model, Cmd Msg, List Out )
undoFailed ctx model failure =
    if failure.status == 401 then
        ( model, Cmd.none, [ SessionEnded ] )

    else
        ( model, Cmd.none, [ Notify failure.message ] )


subscriptions : Context -> Model -> Sub Msg
subscriptions =
    Types.subscriptions


shortcutHints : Locale -> List { group : String, label : String, keys : Shortcut.Keys }
shortcutHints =
    Types.shortcutHints


{-| The live poll names a change: the list asks again and keeps its rows meanwhile.
-}
refreshMsg : Msg
refreshMsg =
    Types.refreshMsg


{-| Ctrl+Z: the newest change a toast still offers to undo.
-}
undoMsg : Msg
undoMsg =
    Types.undoMsg



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    viewWith
        { title = guestOr ctx (CopyForm.myRequests l) (Copy.backlog l)
        , subtitle = guestOr ctx (CopyForm.myRequestsHint l) (Copy.backlogHint l)
        , above = Html.text ""
        }
        ctx
        model


{-| The page with its own heading and, between the heading and the filters, what the caller adds
(the tabs of My issues).
-}
viewWith : { title : String, subtitle : String, above : Html Msg } -> Context -> Model -> Html Msg
viewWith heading ctx model =
    let
        l =
            Settings.locale ctx.settings

        rule =
            ServerList.rule model.list

        parent =
            List.filter (\( name, _ ) -> name == "parent") (ServerList.params model.list) |> List.head
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title heading.title
            , PageHeader.subtitle heading.subtitle
            , PageHeader.actions
                ((if ctx.can "issue.export" then
                    [ Button.view
                        [ Button.id "export-csv"
                        , Button.href (Link.serverFile { url = Api.Issues.exportPath (listParams ctx model), fileName = "tracker-issues.csv" })
                        , Button.settings ctx.settings
                        ]
                        (TextB.downloadCsv l)
                    ]

                  else
                    []
                 )
                    ++ (if ctx.can "issue.create" then
                            [ Button.view [ Button.primary, Button.id "new-issue", Button.href (Link.internal "/issues/new"), Button.settings ctx.settings ] (guestOr ctx (CopyForm.newRequest l) (Copy.newIssue l)) ]

                        else
                            []
                       )
                )
            ]
        , heading.above
        , if Api.Issues.unsupported rule then
            Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (Text.unsupportedRule l)

          else
            Html.text ""
        , case parent of
            Just ( _, key ) ->
                Layout.row [ Layout.gap 2, Layout.alignCenter ]
                    [ Tag.view [ Tag.onRemove ClearParent, Tag.removeId "clear-parent", Tag.removeLabel (Text.clearParent l), Tag.settings ctx.settings ] (Text.parentTag l key) ]

            Nothing ->
                Html.text ""
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsFor ctx model)
            , FilterBar.quick (Fields.pills ctx (model.kind == AllIssues))
            , FilterBar.ariaLabel (Text.filtersLabel l)
            , FilterBar.settings ctx.settings
            ]
            model.list
        , ServerList.viewSavedViews ListMsg
            ([ SavedViews.remote model.views
             , SavedViews.onRetry ReloadViews
             , SavedViews.label (CopyViews.viewsLabel l)
             , SavedViews.settings ctx.settings
             ]
                ++ (if ctx.can "view.share" then
                        [ SavedViews.shareable ]

                    else
                        []
                   )
            )
            model.list
        , summaryLine ctx model
        , issueTable ctx model
        ]


summaryLine : Context -> Model -> Html Msg
summaryLine ctx model =
    case Remote.toMaybe model.summary of
        Just summary ->
            KText.caption (Text.summaryLine (Settings.locale ctx.settings) summary)

        Nothing ->
            Html.text ""


issueTable : Context -> Model -> Html Msg
issueTable ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    ServerList.viewTable ListMsg
        ([ Table.rowId Ids.int .id
         , Table.rowLabel .key
         , Table.ariaLabel (Copy.backlog l)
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
         , Table.onRowClick OpenIssue
         , Table.rowActions
            (\issue ->
                -- A real link: Ctrl+click or the middle button opens the issue in a new tab.
                Menu.link (Text.openIssue l) (Link.internal ("/issues/" ++ issue.key))
                    :: (if ctx.can "issue.edit" then
                            [ Menu.item (Text.assignToMe l) (AssignMe issue) ]

                        else
                            []
                       )
                    ++ (if ctx.can "issue.delete" then
                            [ Menu.item (TextB.rowDelete l) (DeleteIssue issue) ]

                        else
                            []
                       )
            )
         , Table.emptyState [ EmptyState.title (emptyTitle l model.kind), EmptyState.settings ctx.settings ]
         ]
            ++ (if ctx.can "issue.bulk" then
                    [ Table.selectable
                    , Table.bulkActions
                        (Button.view [ Button.small, Button.id "bulk-open", Button.onClick (OpenBulk "status"), Button.settings ctx.settings ] (Copy.editSelected l)
                            :: (if ctx.can "issue.delete" then
                                    [ Button.view [ Button.small, Button.danger, Button.id "bulk-delete-open", Button.onClick (OpenBulk "delete"), Button.settings ctx.settings ] (TextB.rowDelete l) ]

                                else
                                    []
                               )
                        )
                    ]

                else
                    []
               )
        )
        model.list


{-| A guest sees the page as their own requests: the server shows them nothing else.
-}
guestOr : Context -> String -> String -> String
guestOr ctx guest team =
    if ctx.can "issue.edit" then
        team

    else
        guest


emptyTitle : Locale -> Kind -> String
emptyTitle l kind =
    case kind of
        AllIssues ->
            Copy.noIssues l

        MineIssues tab ->
            CopyViews.myEmpty l (Route.myCode tab)
