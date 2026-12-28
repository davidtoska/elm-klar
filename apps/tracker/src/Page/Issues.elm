module Page.Issues exposing
    ( addressChanged
    , init
    , initFor
    , overlays
    , pageKeys
    , refreshMsg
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

import Api exposing (Issue, Page, Project, ProjectDetail, Sprint, User)
import Api.Bulk as Bulk
import Api.Issues exposing (Summary)
import Api.Releases
import Api.Views as Views
import Context exposing (Context, Out(..))
import Copy
import Copy.Bulk as TextB
import Copy.Failure
import Copy.IssueForm as CopyForm
import Copy.Issues as Text
import Copy.Views as CopyViews
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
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
import Page.Issues.Grid as Grid
import Page.Issues.Types as Types exposing (Kind(..), Model, Msg(..), Undo(..), fieldsFor, hiddenFields, listId, listParams, openingOf, pageShortcuts, presetOf, scopeOf, succeeded, toastWith, today)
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
            , list = named
            , projects = Remote.Loading
            , users = []
            , details = Dict.empty
            , sprints = Dict.empty
            , releases = Dict.empty
            , asked = []
            , summary = Remote.NotAsked
            , summaryGeneration = 0
            , bulk = BulkEdit.init (ctx.keySeed ++ "bulk")
            , toasts = Toast.init (listId kind ++ "-toasts")
            , undo = Nothing
            , keys = KlarApi.keys (ctx.keySeed ++ "list")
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
                send change ( from, cmds ) =
                    Views.applyChange (scopeOf model.kind) model.viewRecords change ViewSaved ViewRemoved from
                        |> Tuple.mapSecond (\write -> write :: cmds)

                ( sent, writes ) =
                    List.foldl send ( model, [] ) (SavedViews.changes (ServerList.savedViews model0.list) views)
            in
            ( sent, Cmd.batch (cmd :: writes), outs )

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
                ensureScoped ctx model2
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
ensureScoped : Context -> Model -> ( Model, Cmd Msg )
ensureScoped ctx model =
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
                        , if ctx.can "report.read" then
                            Api.get ("releases?project=" ++ key) Api.Releases.listDecoder (ReleasesReply key)

                          else
                            Cmd.none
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
update ctx msg model0 =
    let
        model =
            if succeeded msg then
                -- The refusal of an earlier try is answered.
                { model0 | toasts = Toast.dismiss "refusal" model0.toasts }

            else
                model0
    in
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        Refresh ->
            refreshed ctx model

        AddressChanged query ->
            follow ctx model (ServerList.fromQueryString query model.list)

        Got request result ->
            case result of
                Err problem ->
                    if KlarApi.sessionEnded problem then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        deliver ctx model request (Err problem)

                Ok page ->
                    deliver ctx model request (Ok { rows = page.items, total = Just page.total })

        SummaryReply generation result ->
            if generation /= model.summaryGeneration then
                ( model, Cmd.none, [] )

            else
                ( { model | summary = Remote.settle model.summary result }, Cmd.none, endedBy result )

        ProjectsReply result ->
            let
                ( next, cmd ) =
                    ensureScoped ctx { model | projects = Remote.settle model.projects result }
            in
            ( next, cmd, endedBy result )

        UsersReply result ->
            ( { model | users = Result.withDefault [] result }, Cmd.none, endedBy result )

        DetailReply key result ->
            case result of
                Ok detail ->
                    scopedArrived ctx { model | details = Dict.insert key detail model.details }

                Err problem ->
                    ( model, Cmd.none, endedBy (Err problem) )

        SprintsReply key result ->
            case result of
                Ok page ->
                    scopedArrived ctx { model | sprints = Dict.insert key page.items model.sprints }

                Err problem ->
                    ( model, Cmd.none, endedBy (Err problem) )

        ReleasesReply key result ->
            case result of
                Ok releases ->
                    scopedArrived ctx { model | releases = Dict.insert key releases model.releases }

                Err problem ->
                    ( model, Cmd.none, endedBy (Err problem) )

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
                    BulkEdit.update (Settings.locale ctx.settings) inner model.bulk

                moved =
                    { model | bulk = bulk }
            in
            case event of
                Just (BulkEdit.Done applied) ->
                    let
                        ( reloaded, request, outs ) =
                            refreshed ctx
                                (if applied.deleted then
                                    { moved | list = (ServerList.mapTable Table.clearSelection moved.list).state }

                                 else
                                    moved
                                )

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
                                (Toast.dismiss "refusal" reloaded.toasts)
                    in
                    ( { reloaded
                        | toasts = toasts
                        , undo =
                            if applied.operation > 0 then
                                Just (UndoBulk applied.operation)

                            else
                                reloaded.undo
                      }
                    , Cmd.batch
                        [ Cmd.map BulkMsg cmd
                        , request
                        , Cmd.map ToastMsg toastCmd
                        , if applied.deleted then
                            -- The bar with the button went away with the selection.
                            Cmd.map ListMsg (ServerList.focus model.list)

                          else
                            Cmd.none
                        ]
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

        UndoNow ->
            case model.undo of
                Just (UndoBulk operation) ->
                    { model | undo = Nothing, toasts = Toast.dismiss "undo" model.toasts }
                        |> Bulk.undo operation UndoneBulk
                        |> quiet

                Just (UndoDelete id _) ->
                    { model | undo = Nothing, toasts = Toast.dismiss "undo" model.toasts }
                        |> Bulk.restoreIssue id Restored
                        |> quiet

                Nothing ->
                    ( model, Cmd.none, [] )

        UndoneBulk reply ->
            answered ctx reply model <|
                \undone settled ->
                    let
                        l =
                            Settings.locale ctx.settings

                        ( reloaded, request, outs ) =
                            refreshed ctx settled

                        ( toasts, toastCmd ) =
                            Toast.push (toastWith ctx "undone" (TextB.undone l undone.undone (List.sum (List.map .count undone.skipped))) Nothing) reloaded.toasts
                    in
                    ( { reloaded | toasts = toasts }, Cmd.batch [ request, Cmd.map ToastMsg toastCmd ], outs )

        Restored reply ->
            answered ctx reply model (\_ -> refreshed ctx)

        DeleteIssue issue ->
            Bulk.deleteIssue issue.id (Deleted issue) model |> quiet

        Deleted issue reply ->
            answered ctx reply model <|
                \_ settled ->
                    let
                        l =
                            Settings.locale ctx.settings

                        ( reloaded, request, outs ) =
                            refreshed ctx { settled | list = (ServerList.mapTable (Table.deselect Ids.int [ issue.id ]) settled.list).state }

                        ( toasts, toastCmd ) =
                            Toast.push (toastWith ctx "undo" (TextB.deletedToast l issue.key) (Just (TextB.undo l))) reloaded.toasts
                    in
                    ( { reloaded | toasts = toasts, undo = Just (UndoDelete issue.id issue.key) }
                    , Cmd.batch [ request, Cmd.map ToastMsg toastCmd, focusBeside issue model ]
                    , outs
                    )

        OpenIssue issue ->
            ( model, Cmd.none, [ Go (IssueRoute issue.key) ] )

        AssignMe issue ->
            Api.Issues.assignTo issue.id issue.version ctx.me Assigned model |> quiet

        Assigned reply ->
            answered ctx reply model <|
                \detail settled ->
                    ( putRow detail.issue settled
                    , Cmd.none
                    , [ Notify (Text.assignedTo (Settings.locale ctx.settings) detail.issue.key) ]
                    )

        ClearParent ->
            follow ctx model (ServerList.setParams [] model.list)
                -- The tag went away with its button.
                |> (\( next, cmd, outs ) -> ( next, Cmd.batch [ cmd, Cmd.map ListMsg (ServerList.focus model.list) ], outs ))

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

                Err problem ->
                    ( { model | views = Remote.settle model.views (Err problem) }, Cmd.none, endedBy result )

        ViewSaved reply ->
            Api.settle reply model |> viewChanged ctx

        ViewRemoved reply ->
            Api.settle reply model |> viewChanged ctx

        NoFocus ->
            ( model, Cmd.none, [] )

        ReloadViews ->
            ( { model | views = Remote.refresh model.views }, Api.get (Views.listPath (scopeOf model.kind)) Views.listDecoder ViewsReply, [] )


quiet : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
quiet ( model, cmd ) =
    ( model, cmd, [] )


{-| The answer to a write: what it changes, or why the server refused it.
-}
answered : Context -> KlarApi.Reply a -> Model -> (a -> Model -> ( Model, Cmd Msg, List Out )) -> ( Model, Cmd Msg, List Out )
answered ctx reply model done =
    case Api.settle reply model of
        ( settled, Ok value ) ->
            done value settled

        ( settled, Err problem ) ->
            refuse ctx problem settled


{-| After a change of the saved views the server's views are read again. A refused one (a name taken, a view
someone else owns) also says why.
-}
viewChanged : Context -> ( Model, Result Remote.Problem a ) -> ( Model, Cmd Msg, List Out )
viewChanged ctx ( model, result ) =
    let
        reading =
            { model | views = Remote.refresh model.views }

        request =
            Api.get (Views.listPath (scopeOf model.kind)) Views.listDecoder ViewsReply
    in
    case result of
        Ok _ ->
            ( reading, request, [ RefreshViews ] )

        Err problem ->
            refuse ctx problem reading |> (\( next, cmd, outs ) -> ( next, Cmd.batch [ cmd, request ], outs ))


{-| The issue as the server has it now, in its place in the list.
-}
putRow : Issue -> Model -> Model
putRow issue model =
    { model
        | list =
            ServerList.mapRows
                (\row ->
                    if row.id == issue.id then
                        issue

                    else
                        row
                )
                model.list
    }


{-| A deleted row goes away with its menu button: the keyboard goes to the row beside it, or to the empty table.
-}
focusBeside : Issue -> Model -> Cmd Msg
focusBeside issue model =
    case ServerList.rows model.list |> Remote.toMaybe |> Maybe.withDefault [] |> Ui.beside .id issue.id of
        Just other ->
            Klar.focus (Table.rowActionsId Ids.int other.id (ServerList.table model.list)) NoFocus

        Nothing ->
            Cmd.map ListMsg (ServerList.focus model.list)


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
endedBy : Result Remote.Problem a -> List Out
endedBy result =
    case result of
        Err problem ->
            if KlarApi.sessionEnded problem then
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


{-| A change the server refused: a red toast, in view wherever the list is scrolled. A 409 about one issue carries it
as it is now: its row changes in place, so it does not move away from the keyboard. After any other 409 (the
project was archived) the list asks again.
-}
refuse : Context -> Remote.Problem -> Model -> ( Model, Cmd Msg, List Out )
refuse ctx problem model =
    if KlarApi.sessionEnded problem then
        ( model, Cmd.none, [ SessionEnded ] )

    else
        let
            ( asked, request, outs ) =
                if Remote.kind problem == Remote.conflict then
                    case Remote.extension "current" Api.issueDetailDecoder problem of
                        Just current ->
                            ( putRow current.issue model, Cmd.none, [] )

                        Nothing ->
                            refreshed ctx model

                else
                    ( model, Cmd.none, [] )

            ( toasts, cmd ) =
                Toast.push [ Toast.tone Theme.Danger, Toast.key "refusal", Toast.message (Copy.Failure.message (Settings.locale ctx.settings) problem), Toast.settings ctx.settings ] asked.toasts
        in
        ( { asked | toasts = toasts }, Cmd.batch [ request, Cmd.map ToastMsg cmd ], NoticeOver :: outs )


{-| The keys of a selection (s, a, p, l open the bulk edit): they join the root's one list while the page is shown.
-}
pageKeys : Locale -> List (Shortcut.Shortcut Msg)
pageKeys =
    pageShortcuts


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
        { title = Context.issuesTitle ctx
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
        , Grid.issueTable ctx model
        ]


summaryLine : Context -> Model -> Html Msg
summaryLine ctx model =
    case Remote.toMaybe model.summary of
        Just summary ->
            KText.caption (Text.summaryLine (Settings.locale ctx.settings) summary)

        Nothing ->
            Html.text ""


{-| A guest sees the page as their own requests: the server shows them nothing else.
-}
guestOr : Context -> String -> String -> String
guestOr ctx guest team =
    if Context.isCustomer ctx then
        guest

    else
        team
