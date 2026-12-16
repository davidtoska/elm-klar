module Page.Issue.View exposing (conflictOverlay, view)

{-| The screen of one issue: header, side controls, description, comments and history. The state and
the updates are in `Page.Issue`; the model and messages in `Page.Issue.Types`.
-}

import Api exposing (Activity, Comment, Issue, IssueDetail)
import Context exposing (Context)
import Copy
import Copy.Activity
import Copy.IssuePage as IP
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Breadcrumbs as Breadcrumbs
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.InlineEdit as InlineEdit
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Markdown as Markdown
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.StateMachine as Machine
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Page.Issue.Types exposing (Model, Msg(..), Save(..), canEdit, canEditText, pageShortcuts, statusNameOf)
import Ui
import Workflow


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    -- The page takes focus when it is entered (Page.Issue.init), so that the keys reach `listen`.
    Html.div [ Shortcut.listen ShortcutMsg pageShortcuts model.shortcuts, Attr.id "issue-page", Attr.tabindex -1 ]
        [ Layout.stack [ Layout.gap 4 ]
            (PageHeader.view
                [ PageHeader.title model.issueKey
                , PageHeader.breadcrumbs (breadcrumbs ctx model)
                , PageHeader.backLink { href = "/issues", label = Copy.backlog l }
                , PageHeader.actions (headerActions ctx model)
                ]
                :: RemoteView.view [ RemoteView.id "issue-detail", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ] model.detail (detailBody ctx model)
            )
        ]


{-| Issues, the project's issues, the epic when there is one, and this issue.
-}
breadcrumbs : Context -> Model -> Html Msg
breadcrumbs ctx model =
    let
        l =
            Settings.locale ctx.settings

        detail =
            Remote.toMaybe model.detail

        project =
            case detail of
                Just d ->
                    [ Breadcrumbs.link { label = d.issue.projectKey, href = "/projects/" ++ String.fromInt d.issue.projectId } ]

                Nothing ->
                    []

        epic =
            case detail of
                Just d ->
                    if d.issue.parentKey == "" then
                        []

                    else
                        [ Breadcrumbs.link { label = d.issue.parentKey, href = "/issues/" ++ d.issue.parentKey } ]

                Nothing ->
                    []
    in
    Breadcrumbs.viewStatic
        [ Breadcrumbs.ariaLabel (IP.crumbsLabel l)
        , Breadcrumbs.settings ctx.settings
        , Breadcrumbs.items
            (Breadcrumbs.link { label = Copy.backlog l, href = "/issues" }
                :: project
                ++ epic
                ++ [ Breadcrumbs.text model.issueKey ]
            )
        ]


headerActions : Context -> Model -> List (Html Msg)
headerActions ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    case Remote.toMaybe model.detail of
        Just d ->
            [ Button.view
                [ Button.id "watch-issue"
                , Button.onClick WatchToggle
                , Button.settings ctx.settings
                ]
                (if List.any (\p -> p.id == ctx.me) d.watchers then
                    IP.stopWatching l

                 else
                    IP.watch l
                )
            , if ctx.can "issue.edit" then
                Button.view [ Button.id "edit-issue", Button.href (Link.internal ("/issues/" ++ model.issueKey ++ "/edit")), Button.settings ctx.settings ] (Copy.edit l)

              else
                Html.text ""
            ]

        Nothing ->
            []


saveNote : Context -> Model -> String -> Html Msg
saveNote ctx model field =
    let
        l =
            Settings.locale ctx.settings
    in
    case Dict.get field model.saves of
        Just Saving ->
            Text.caption (Copy.loading l)

        Just (Failed message) ->
            Layout.row [ Layout.gap 2, Layout.alignCenter ]
                [ Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] (IP.notSaved l message)
                , Button.view [ Button.small, Button.onClick (Retry field), Button.settings ctx.settings ] (Copy.retry l)
                ]

        Nothing ->
            Html.text ""


detailBody : Context -> Model -> IssueDetail -> List (Html Msg)
detailBody ctx model detail =
    let
        l =
            Settings.locale ctx.settings

        issue =
            detail.issue

        editable =
            canEdit ctx detail

        hint =
            if editable then
                Nothing

            else if detail.archived then
                Just (IP.archivedBanner l)

            else
                Just (IP.needs l "issue.edit")

        controlHint attrs =
            case hint of
                Just text ->
                    Select.hint text :: attrs

                Nothing ->
                    attrs

        machine =
            Workflow.toMachine l { mode = detail.workflowMode, statuses = detail.workflow, transitions = detail.transitions, current = issue.status }

        statusOptions =
            if detail.workflowMode == "strict" then
                List.filter (\s -> s.key == issue.status || List.any (\t -> t.from == issue.status && t.to == s.key) detail.transitions) detail.workflow

            else
                detail.workflow
    in
    [ InlineEdit.view TitleMsg
        [ InlineEdit.ariaLabel (IP.titleLabel l)
        , InlineEdit.required
        , InlineEdit.maxLength 200
        , InlineEdit.disabled (not (canEditText ctx detail))
        , InlineEdit.settings ctx.settings
        ]
        model.title
    , if detail.archived then
        Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (IP.archivedBanner l)

      else
        Html.text ""
    , if detail.blocked then
        Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (IP.blockedAlert l)

      else
        Html.text ""
    , Layout.grid [ Layout.columns 2, Layout.gap 4, Layout.minColumn 420 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ descriptionCard ctx model detail
            , Card.view [ Card.title (Copy.status l) ]
                [ Machine.view
                    ([ Machine.settings ctx.settings, Machine.id "issue-machine" ]
                        ++ (if editable then
                                [ Machine.onTransition MoveTo ]

                            else
                                []
                           )
                    )
                    machine
                ]
            ]
        , Card.view [ Card.title (IP.details l) ]
            [ Layout.stack [ Layout.gap 4 ]
                [ Select.view StatusMsg
                    (controlHint
                        [ Select.label (Copy.status l)
                        , Select.options (List.map (\s -> Select.option s.key s.name) statusOptions)
                        , Select.disabled (not editable)
                        , Select.settings ctx.settings
                        ]
                    )
                    model.status
                , saveNote ctx model "status"
                , Select.view PriorityMsg
                    (controlHint
                        [ Select.label (Copy.priority l)
                        , Select.options (List.map (\p -> Select.option p (Copy.priorityName l p)) [ "low", "medium", "high", "urgent" ])
                        , Select.disabled (not editable)
                        , Select.settings ctx.settings
                        ]
                    )
                    model.priority
                , saveNote ctx model "priority"
                , Select.view AssigneeMsg
                    (controlHint
                        [ Select.label (Copy.assignee l)
                        , Select.options (List.map (\u -> Select.option u.id u.name) model.people)
                        , Select.clearable
                        , Select.placeholder (Copy.unassigned l)
                        , Select.disabled (not editable)
                        , Select.settings ctx.settings
                        ]
                    )
                    model.assignee
                , saveNote ctx model "assigneeId"
                , Select.view EstimateMsg
                    (controlHint
                        [ Select.label (Copy.estimate l)
                        , Select.options (List.map (\n -> Select.option n (String.fromInt n)) (estimateChoices issue.estimate))
                        , Select.disabled (not editable)
                        , Select.settings ctx.settings
                        ]
                    )
                    model.estimate
                , saveNote ctx model "estimate"
                , Select.view SprintMsg
                    (controlHint
                        [ Select.label (Copy.sprint l)
                        , Select.options (sprintOptions model issue)
                        , Select.clearable
                        , Select.placeholder (Copy.noSprint l)
                        , Select.disabled (not editable)
                        , Select.settings ctx.settings
                        ]
                    )
                    model.sprint
                , saveNote ctx model "sprintId"
                , if issue.issueType == "epic" then
                    Html.text ""

                  else
                    Layout.stack [ Layout.gap 4 ]
                        [ Select.view ParentMsg
                            (controlHint
                                [ Select.label (Copy.parent l)
                                , Select.options (parentOptions model issue)
                                , Select.clearable
                                , Select.placeholder (Copy.noParent l)
                                , Select.disabled (not editable)
                                , Select.settings ctx.settings
                                ]
                            )
                            model.parent
                        , saveNote ctx model "parentId"
                        ]
                , MultiSelect.view LabelsMsg
                    ([ MultiSelect.label (Copy.labelsLabel l)
                     , MultiSelect.options (labelOptions model issue)
                     , MultiSelect.disabled (not editable || Dict.get "labels" model.saves == Just Saving)
                     , MultiSelect.settings ctx.settings
                     ]
                        ++ (case hint of
                                Just text ->
                                    [ MultiSelect.hint text ]

                                Nothing ->
                                    []
                           )
                    )
                    model.labels
                , saveNote ctx model "labels"
                , Layout.stack [ Layout.gap 1 ]
                    [ Text.strong (Copy.dueDate l)
                    , InlineEdit.view DueMsg
                        [ InlineEdit.date
                        , InlineEdit.ariaLabel (Copy.dueDate l)
                        , InlineEdit.emptyText "-"
                        , InlineEdit.disabled (not editable)
                        , InlineEdit.settings ctx.settings
                        ]
                        model.due
                    , saveNote ctx model "dueDate"
                    ]
                , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                    [ DescriptionList.text "Type" (Copy.issueType l issue.issueType)
                    , DescriptionList.text (Copy.reporter l) detail.reporterName
                    , DescriptionList.maybe (IP.watchers l) (Ui.nonEmpty (String.join ", " (List.map .name detail.watchers)))
                    , DescriptionList.text (Copy.updated l) (Ui.timeText ctx.settings issue.updatedAt)
                    ]
                ]
            ]
        ]
    , childrenCard ctx detail
    , commentsCard ctx model detail
    , Card.view [ Card.title (Copy.history l) ]
        (RemoteView.view [ RemoteView.id "issue-history", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ]
            model.activity
            (\page ->
                if List.isEmpty page.items then
                    [ Text.muted (Copy.noActivity l) ]

                else
                    [ historyView ctx detail page.items ]
            )
        )
    ]


{-| The project's sprints that can take issues, and the issue's own when it is a closed one.
-}
sprintOptions : Model -> Issue -> List (Select.Option Int)
sprintOptions model issue =
    List.filter (\s -> s.state /= "closed" || Just s.id == issue.sprintId) model.sprints
        |> List.map (\s -> ( s.id, s.name ))
        |> withCurrent issue.sprintId issue.sprintName


{-| The project's epics other than the issue itself.
-}
parentOptions : Model -> Issue -> List (Select.Option Int)
parentOptions model issue =
    List.filter (\e -> e.id /= issue.id) model.epics
        |> List.map (\e -> ( e.id, e.key ++ " " ++ e.title ))
        |> withCurrent issue.parentId issue.parentKey


labelOptions : Model -> Issue -> List (Select.Option String)
labelOptions model issue =
    let
        names =
            List.map .name model.projectLabels

        missing =
            List.filter (\n -> not (List.member n names)) issue.labels
    in
    List.map (\n -> Select.option n n) (names ++ missing)


withCurrent : Maybe Int -> String -> List ( Int, String ) -> List (Select.Option Int)
withCurrent current name choices =
    let
        all =
            case current of
                Just id ->
                    if List.any (\( other, _ ) -> other == id) choices then
                        choices

                    else
                        ( id, name ) :: choices

                Nothing ->
                    choices
    in
    List.map (\( id, label ) -> Select.option id label) all


estimateChoices : Int -> List Int
estimateChoices current =
    let
        base =
            [ 0, 1, 2, 3, 5, 8, 13, 21 ]
    in
    if List.member current base then
        base

    else
        List.sort (current :: base)


descriptionCard : Context -> Model -> IssueDetail -> Html Msg
descriptionCard ctx model detail =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view
        [ Card.title (Copy.description l)
        , Card.actions
            (if model.descEditor == Nothing && canEditText ctx detail then
                [ Button.view [ Button.id "edit-description", Button.small, Button.onClick EditDescription, Button.settings ctx.settings ] (IP.descriptionEdit l) ]

             else
                []
            )
        ]
        [ case model.descEditor of
            Just editor ->
                Layout.stack [ Layout.gap 3 ]
                    [ MarkdownEditor.view DescriptionMsg
                        [ MarkdownEditor.label (Copy.description l)
                        , MarkdownEditor.labelHidden
                        , MarkdownEditor.rows 8
                        , MarkdownEditor.maxLength 20000
                        , MarkdownEditor.settings ctx.settings
                        ]
                        editor
                    , saveNote ctx model "description"
                    , Layout.row [ Layout.gap 2 ]
                        [ Button.view
                            [ Button.id "save-description"
                            , Button.primary
                            , Button.onClick SaveDescription
                            , Button.loading (Dict.get "description" model.saves == Just Saving)
                            , Button.settings ctx.settings
                            ]
                            (Copy.save l)
                        , Button.view [ Button.onClick CancelDescription, Button.settings ctx.settings ] (Copy.cancel l)
                        ]
                    ]

            Nothing ->
                if detail.description == "" then
                    Text.muted "-"

                else
                    Markdown.view [ Markdown.headingOffset 2, Markdown.settings ctx.settings ] detail.descriptionLinked
        ]


childrenCard : Context -> IssueDetail -> Html Msg
childrenCard ctx detail =
    let
        l =
            Settings.locale ctx.settings
    in
    if detail.issue.issueType == "epic" then
        Card.view [ Card.title (Copy.children l) ]
            [ if List.isEmpty detail.children then
                Text.muted (Copy.noChildren l)

              else
                Layout.stack [ Layout.gap 2 ]
                    (List.map
                        (\child ->
                            Layout.row [ Layout.gap 3, Layout.alignCenter ]
                                [ Link.view [ Link.settings ctx.settings ] (Link.internal ("/issues/" ++ child.key)) child.key
                                , Text.text child.title
                                , Ui.statusBadge child
                                ]
                        )
                        detail.children
                    )
            ]

    else
        Html.text ""


commentsCard : Context -> Model -> IssueDetail -> Html Msg
commentsCard ctx model detail =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view [ Card.title (Copy.comments l ++ " (" ++ String.fromInt detail.commentCount ++ ")") ]
        [ Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "issue-comments", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ]
                model.comments
                (\page ->
                    if List.isEmpty page.items then
                        [ Text.muted (Copy.noComments l) ]

                    else
                        List.map (commentView ctx.settings) page.items
                )
                ++ [ TextArea.view
                        [ TextArea.id "comment-body"
                        , TextArea.label (Copy.comment l)
                        , TextArea.placeholder (Copy.commentPlaceholder l)
                        , TextArea.hint (Copy.commentMarkdown l)
                        , TextArea.value model.commentDraft
                        , TextArea.onInput CommentInput
                        , TextArea.onCtrlEnter SubmitComment
                        , TextArea.errorMaybe model.commentProblem
                        , TextArea.rows 3
                        , TextArea.settings ctx.settings
                        ]
                   , Layout.row [] [ Button.view [ Button.primary, Button.onClick SubmitComment, Button.disabled (String.trim model.commentDraft == ""), Button.loading model.commentBusy, Button.settings ctx.settings ] (Copy.saveComment l) ]
                   ]
            )
        ]


commentView : Settings -> Comment -> Html Msg
commentView settings c =
    Layout.stack [ Layout.gap 1 ]
        [ Layout.row [ Layout.gap 2, Layout.alignBaseline ]
            [ Text.strong c.authorName
            , Text.caption (Ui.timeText settings c.createdAt)
            ]
        , Markdown.view [ Markdown.headingOffset 3, Markdown.settings settings ] c.body
        ]


{-| The history, newest first, grouped by day; a changed description carries the diff of old and new.
-}
historyView : Context -> IssueDetail -> List Activity -> Html Msg
historyView ctx detail items =
    let
        l =
            Settings.locale ctx.settings

        eventOf a =
            Timeline.event ("activity-" ++ String.fromInt a.id)
                a.at
                (Copy.Activity.line l (statusNameOf detail) { actor = a.actorName, kind = a.kind, field = a.field, old = a.oldValue, new = a.newValue })
                |> (if a.field == "description" && (a.kind == "changed" || a.kind == "undone") then
                        Timeline.withDetails (Diff.viewStatic [ Diff.settings ctx.settings, Diff.ariaLabel (Copy.description l), Diff.maxHeight 240 ] (Diff.lines [] a.oldValue a.newValue))

                    else
                        identity
                   )
    in
    Timeline.view [ Timeline.settings ctx.settings, Timeline.ariaLabel (IP.historyLabel l), Timeline.id "issue-timeline" ] (List.map eventOf items)


conflictOverlay : Context -> Model -> Overlay Msg
conflictOverlay ctx model =
    let
        l =
            Settings.locale ctx.settings

        ( mine, theirs ) =
            case model.conflict of
                Just c ->
                    ( c.change.text, c.theirs )

                Nothing ->
                    ( "", "" )
    in
    Modal.view ConflictModalMsg
        [ Modal.settings ctx.settings
        , Modal.large
        , Modal.static
        , Modal.footer
            [ Button.view [ Button.id "take-theirs", Button.onClick TakeTheirs, Button.settings ctx.settings ] (IP.takeTheirs l)
            , Button.view [ Button.id "keep-mine", Button.primary, Button.onClick KeepMine, Button.settings ctx.settings ] (IP.keepMine l)
            ]
        ]
        model.conflictModal
        (IP.conflictTitle l (Copy.fieldName l "description"))
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.text (IP.conflictBody l)
            , Text.caption (IP.theirs l ++ " -> " ++ IP.mine l)
            , Diff.viewStatic [ Diff.settings ctx.settings, Diff.ariaLabel (Copy.description l), Diff.maxHeight 320 ] (Diff.lines [] theirs mine)
            ]
        ]
