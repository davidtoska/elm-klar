module Page.Issues exposing
    ( Model
    , Msg
    , addressChanged
    , init
    , overlays
    , update
    , view
    , visibleKeys
    )

{-| All issues: a `ServerList` with the filter bar, the totals line of the same filters and
the bulk edit of the ticked rows. The list is in the address; the filters are the server's
one-parameter-per-field filters (`Api.Issues.ruleParams`).
-}

import Api exposing (Failure, Issue, Page, Project, ProjectDetail, Sprint, User)
import Api.Issues exposing (Summary)
import Context exposing (Context, Out(..))
import Copy
import Copy.IssueForm as CopyForm
import Copy.Issues as Text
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
import Klar.Menu as Menu
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule exposing (Operator(..))
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Tag as Tag
import Klar.Text as KText
import Klar.Theme as Theme
import Page.BulkEdit as BulkEdit
import Route exposing (Route(..))
import Ui


type alias Model =
    { list : ServerList.State Int Issue
    , projects : Remote (List Project)
    , users : List User
    , details : Dict String ProjectDetail
    , sprints : Dict String (List Sprint)
    , asked : List String
    , summary : Remote Summary
    , summaryGeneration : Int
    , bulk : BulkEdit.Model
    }


type Msg
    = ListMsg (ServerList.Msg Issue)
    | Got ServerList.Request (Result Failure (Page Issue))
    | SummaryReply Int (Result Failure Summary)
    | ProjectsReply (Result Failure (List Project))
    | UsersReply (Result Failure (List User))
    | DetailReply String (Result Failure ProjectDetail)
    | SprintsReply String (Result Failure (Page Sprint))
    | AddressChanged String
    | OpenBulk
    | BulkMsg BulkEdit.Msg
    | OpenIssue Issue
    | AssignMe Issue
    | Assigned (Result Failure Api.IssueDetail)
    | ClearParent


addressChanged : String -> Msg
addressChanged =
    AddressChanged


{-| The keys of the rows on the screen, in order: the issue page's `[` and `]` walk them (`ListContext`).
-}
visibleKeys : Model -> List String
visibleKeys model =
    ServerList.rows model.list |> Remote.toMaybe |> Maybe.map (List.map .key) |> Maybe.withDefault []


init : Context -> ( Model, Cmd Msg, List Out )
init ctx =
    let
        first =
            ServerList.init "issues" []

        -- The server's own order, newest change first, shown on the column and kept out of the address.
        named =
            ServerList.setParamNames [ "parent" ] first.state
                |> ServerList.setDefaultSort [ ( Table.columnId "updated", Table.Descending ) ]
                |> .state

        model =
            { list = named
            , projects = Remote.Loading
            , users = []
            , details = Dict.empty
            , sprints = Dict.empty
            , asked = []
            , summary = Remote.NotAsked
            , summaryGeneration = 0
            , bulk = BulkEdit.init (ctx.keySeed ++ "-bulk-")
            }

        ( next, cmd, outs ) =
            follow ctx model (ServerList.fromQueryString ctx.query named)
    in
    ( next
    , Cmd.batch
        [ cmd
        , Api.get "projects" Api.projectsDecoder ProjectsReply
        , Api.get "users" Api.usersDecoder UsersReply
        ]
    , outs
    )


today : Context -> Date
today ctx =
    Date.fromIso ctx.today
        |> Maybe.withDefault (Settings.today ctx.settings |> Maybe.withDefault (Date.fromParts 2026 12 15 |> Maybe.withDefault (Date.fromEpochDay 0)))



-- FIELDS


choice : String -> String -> Rule.Choice
choice value label =
    { value = value, label = label }


choiceField : String -> String -> List Rule.Choice -> List Operator -> Rule.Field Issue
choiceField id label choices operators =
    Rule.bareField id label (Rule.choiceKind choices)
        |> Rule.withOperators operators


multi : List Operator
multi =
    [ Is, IsAnyOf, IsNot, IsNoneOf ]


{-| The fields that need no project, and those of the one project the rule names (status,
sprint, label), once its data is here.
-}
fieldsFor : Context -> Model -> List (Rule.Field Issue)
fieldsFor ctx model =
    let
        l =
            Settings.locale ctx.settings

        projects =
            Remote.toMaybe model.projects |> Maybe.withDefault []

        base =
            [ choiceField "project" (Copy.project l) (List.map (\p -> choice p.key (p.key ++ " · " ++ p.name)) projects) [ Is, IsAnyOf ]
            , choiceField "type" "Type" (List.map (\t -> choice t (Copy.issueType l t)) [ "epic", "story", "task", "bug" ]) multi
            , choiceField "priority" (Copy.priority l) (List.map (\p -> choice p (Copy.priorityName l p)) [ "urgent", "high", "medium", "low" ]) multi
            , choiceField "assignee"
                (Text.assigned l)
                (choice "me" (Text.me l) :: List.map (\u -> choice (String.fromInt u.id) u.name) model.users)
                (multi ++ [ IsEmpty ])
            , choiceField "category" (Text.category l) (List.map (\c -> choice c (Text.categoryName l c)) [ "todo", "doing", "done" ] ++ [ choice "open" (Text.pillOpen l) ]) [ Is ]
            , Rule.bareField "due" (Text.dueDate l) Rule.dateKind
                |> Rule.withOperators [ OnOrAfter, OnOrBefore, Between, InLastDays, InNextDays ]
            , Rule.bareField "blocked" (Text.blocked l) Rule.booleanKind |> Rule.withOperators [ IsTrue, IsFalse ]
            , Rule.bareField "overdue" (Text.overdue l) Rule.booleanKind |> Rule.withOperators [ IsTrue, IsFalse ]
            ]
    in
    case singleProject base (ServerList.rule model.list) of
        Just key ->
            base
                ++ List.filterMap identity
                    [ Dict.get key model.details
                        |> Maybe.map (\d -> choiceField "status" (Copy.status l) (List.map (\s -> choice s.key s.name) d.workflow) multi)
                    , Dict.get key model.sprints
                        |> Maybe.map
                            (\sprints ->
                                choiceField "sprint"
                                    (Text.sprint l)
                                    (choice "active" (Text.sprintActive l) :: List.map (\s -> choice (String.fromInt s.id) s.name) sprints)
                                    (multi ++ [ IsEmpty ])
                            )
                    , Dict.get key model.details
                        |> Maybe.map (\d -> choiceField "label" (Text.label l) (List.map (\x -> choice x.name x.name) d.labels) multi)
                    ]

        Nothing ->
            base


singleProject : List (Rule.Field Issue) -> Rule.Rule -> Maybe String
singleProject fields rule =
    case Rule.valuesOf fields "project" rule of
        Just [ key ] ->
            Just key

        _ ->
            Nothing


scopedIds : List String
scopedIds =
    [ "status", "sprint", "label" ]


withoutScoped : Rule.Rule -> Rule.Rule
withoutScoped rule =
    List.foldl (\id r -> Rule.setConditionOn id Nothing r) rule scopedIds


hasScoped : Rule.Rule -> Bool
hasScoped rule =
    withoutScoped rule /= rule


pills : Context -> List ( String, Rule.Rule )
pills ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    [ ( Text.pillOpen l, Rule.is "category" "open" )
    , ( Text.pillMine l, Rule.is "assignee" "me" )
    , ( Text.pillOverdue l, Rule.when "overdue" IsTrue [] )
    ]



-- STEPS


{-| The one place that turns what the list asks for into commands: the rows, the totals of the
same filters, the address, and the data of the one project the filters name.
-}
follow : Context -> Model -> ServerList.Step Int Issue -> ( Model, Cmd Msg, List Out )
follow ctx model0 step =
    let
        model1 =
            { model0 | list = step.state }

        fields =
            fieldsFor ctx model1

        rule =
            ServerList.rule step.state

        project =
            singleProject fields rule
    in
    if project == Nothing && hasScoped rule then
        -- Status, sprint and label belong to one project: with none or two, their conditions go.
        follow ctx model1 (ServerList.setRule (withoutScoped rule) step.state)

    else
        let
            ( model2, fetches ) =
                List.foldl
                    (\request ( m, cmds ) ->
                        let
                            ruleParts =
                                Api.Issues.ruleParams (today ctx) fields request.rule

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
            Rule.valuesOf [ Rule.bareField "project" "" (Rule.choiceKind (List.map (\p -> choice p.key p.key) projects)) ] "project" (ServerList.rule model.list)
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

        OpenBulk ->
            case ServerList.target Ids.int model.list of
                Just (ServerList.Picked ids) ->
                    if List.isEmpty ids then
                        ( model, Cmd.none, [] )

                    else
                        let
                            ( bulk, cmd ) =
                                BulkEdit.open "bulk-open" ids model.bulk
                        in
                        ( { model | bulk = bulk }, Cmd.map BulkMsg cmd, [] )

                Just (ServerList.Matching _) ->
                    -- Edits across pages belong on the backend (S17); here only the ticked rows change.
                    ( model, Cmd.none, [ Notify (Copy.bulkSelectSelected (Settings.locale ctx.settings)) ] )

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
                Just (BulkEdit.Applied count) ->
                    let
                        ( reloaded, request, outs ) =
                            refreshed ctx moved
                    in
                    ( reloaded
                    , Cmd.batch [ Cmd.map BulkMsg cmd, request ]
                    , Notify (Copy.bulkDone (Settings.locale ctx.settings) count) :: outs
                    )

                Just BulkEdit.Expired ->
                    ( moved, Cmd.map BulkMsg cmd, [ SessionEnded ] )

                Nothing ->
                    ( moved, Cmd.map BulkMsg cmd, [] )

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


{-| A list answer: a 401 was checked before this, so what is left is the list's to show.
-}
deliver : Context -> Model -> ServerList.Request -> Result Remote.Problem (ServerList.Answer Issue) -> ( Model, Cmd Msg, List Out )
deliver ctx model request answer =
    follow ctx model (ServerList.update (ServerList.got request answer) model.list)


{-| The data of the one project came: the first request went without its conditions, so ask again.
-}
scopedArrived : Context -> Model -> ( Model, Cmd Msg, List Out )
scopedArrived ctx model =
    if hasScoped (ServerList.rule model.list) then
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
    [ BulkEdit.overlay ctx model.bulk |> Overlay.map BulkMsg ]



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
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
            [ PageHeader.title (guestOr ctx (CopyForm.myRequests l) (Copy.backlog l))
            , PageHeader.subtitle (guestOr ctx (CopyForm.myRequestsHint l) (Copy.backlogHint l))
            , PageHeader.actions
                (if ctx.can "issue.create" then
                    [ Button.view [ Button.primary, Button.id "new-issue", Button.href (Link.internal "/issues/new"), Button.settings ctx.settings ] (guestOr ctx (CopyForm.newRequest l) (Copy.newIssue l)) ]

                 else
                    []
                )
            ]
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
            , FilterBar.quick (pills ctx)
            , FilterBar.ariaLabel (Text.filtersLabel l)
            , FilterBar.settings ctx.settings
            ]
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
            )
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
        model.list


{-| A guest sees the page as their own requests: the server shows them nothing else.
-}
guestOr : Context -> String -> String -> String
guestOr ctx guest team =
    if ctx.can "issue.edit" then
        team

    else
        guest
