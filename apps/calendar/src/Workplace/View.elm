module Workplace.View exposing (view)

{-| What the workplace page draws: the header, the tabs (overview, tasks, approvals,
employees, projects, audit trail) and the task detail with its approval flow. The state
and the requests are `Workplace`.
-}

import Context exposing (Context)
import Copy.Work as Copy
import Dict
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Autocomplete as Autocomplete
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as Segmented
import Klar.Select as Select
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route
import Workplace exposing (Model, Msg(..), Section(..), Snapshot, Task, busy, field)


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.padding 6, Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.pageTitle l), PageHeader.subtitle (Copy.subtitle l) ]
        , Layout.row [ Layout.wrap, Layout.gap 2 ]
            [ if Remote.toMaybe model.data |> Maybe.map manager |> Maybe.withDefault False then
                Button.view [ Button.settings ctx.settings, Button.primary, Button.onClick Compose ] (Copy.assignTask l)

              else
                Html.text ""
            , Button.view [ Button.settings ctx.settings, Button.onClick Reload, Button.ariaDisabled (busy model) ] (Copy.refresh l)
            , Button.view [ Button.settings ctx.settings, Button.href (Link.internal "#/") ] (Copy.openCalendar l)
            , Button.view [ Button.settings ctx.settings, Button.href (Link.internal "#/invitations") ] (Copy.myInvitations l)
            ]
        , if placeOf model == AtTop then
            outcome ctx model

          else
            Html.text ""
        , Layout.stack []
            (RemoteView.view [ RemoteView.settings ctx.settings, RemoteView.id "work-data", RemoteView.onRetry Reload ]
                model.data
                (\data ->
                    [ Text.secondary (Copy.signedInAs l data.me data.role)
                    , Tabs.view TabMsg
                        [ Tabs.settings ctx.settings
                        , Tabs.ariaLabel (Copy.sections l)
                        , Tabs.tabs
                            [ Tabs.tab Overview (Copy.overview l) |> Tabs.withPanel (\_ -> overview ctx model data)
                            , Tabs.tab Tasks (Copy.tasks l) |> Tabs.withPanel (\_ -> taskPage ctx model data)
                            , Tabs.tab Approvals (Copy.approvals l) |> Tabs.withPanel (\_ -> taskPage ctx model data)
                            , Tabs.tab Employees (Copy.employees l) |> Tabs.withPanel (\_ -> employeePage ctx model data)
                            , Tabs.tab Projects (Copy.projects l) |> Tabs.withPanel (\_ -> projectPage ctx data)
                            , Tabs.tab Activity (Copy.trail l) |> Tabs.withPanel (\_ -> auditPage ctx data)
                            ]
                        ]
                        model.tabs
                    ]
                )
            )
        ]


{-| Where the result of a write is told: beside the button that was pressed, while that is on the page.
-}
type Place
    = AtTop
    | InForm
    | InTask


placeOf : Model -> Place
placeOf model =
    let
        tab =
            Tabs.active model.tabs
    in
    case ( model.lastWrite, Remote.toMaybe model.data ) of
        ( Just ( "/tasks", _ ), Just data ) ->
            if tab == Overview && manager data then
                InForm

            else
                AtTop

        ( Just ( path, _ ), Just data ) ->
            if (tab == Tasks || tab == Approvals) && path == "/tasks/" ++ model.selected && Workplace.openTask model data /= Nothing then
                InTask

            else
                AtTop

        _ ->
            AtTop


outcome : Context -> Model -> Html Msg
outcome ctx model =
    -- klar-lint: verified the submission only reports the result of a write; what a field misses stands at the field, so there is nothing for a summary to list
    Submission.view [ FormLayout.onRetry RetryWrite, FormLayout.settings ctx.settings ] model.submission


{-| The field for the project of a new task: the projects there are, and a word when the name is a new one.
-}
projectField : Context -> Model -> Snapshot -> Html Msg
projectField ctx model data =
    let
        l =
            Context.locale ctx
    in
    Autocomplete.view NewProjectMsg
        [ Autocomplete.settings ctx.settings
        , Autocomplete.label (Copy.project l)
        , Autocomplete.required
        , Autocomplete.options (List.map (\p -> Select.option p.name p.name) data.projects)
        , Autocomplete.hint
            (if Workplace.isNewProject model then
                Copy.newProject l (String.trim (Autocomplete.text model.newProject))

             else
                Copy.projectHint l
            )
        , Autocomplete.errorMaybe (Workplace.problem l "work-project" model)
        , Autocomplete.disabled (busy model)
        ]
        model.newProject


overview : Context -> Model -> Snapshot -> Html Msg
overview ctx model data =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.grid [ Layout.minColumn 170 ]
            (List.map (\( key, label ) -> Card.view [ Card.title label ] [ Text.figure (Dict.get key data.stats |> Maybe.withDefault 0 |> Format.int l) ])
                [ ( "employees", Copy.employees l ), ( "tasks", Copy.workItems l ), ( "review", Copy.awaiting l ), ( "done", Copy.completed l ), ( "mine", Copy.myOpen l ) ]
            )
        , Card.view [ Card.title (Copy.aboutTitle l) ]
            [ Text.paragraph (Copy.size l { employees = Dict.get "employees" data.stats |> Maybe.withDefault 0, tasks = Dict.get "tasks" data.stats |> Maybe.withDefault 0, projects = List.length data.projects })
            , Text.paragraph (Copy.aboutFlow l)
            , Text.paragraph (Copy.aboutRoles l)
            ]
        , projectPage ctx data
        , if manager data then
            createForm ctx model data

          else
            Text.secondary (Copy.readOnlyRole l)
        ]


manager : Snapshot -> Bool
manager data =
    data.role == "admin" || data.role == "manager"


createForm : Context -> Model -> Snapshot -> Html Msg
createForm ctx model data =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.assignTitle l) ]
        [ FormLayout.view [ FormLayout.onSubmit Create, FormLayout.settings ctx.settings ]
            [ FormLayout.grid 2
                [ TextInput.view [ TextInput.settings ctx.settings, TextInput.id "work-title", TextInput.label (Copy.taskTitle l), TextInput.required, TextInput.maxLength 160, TextInput.value (field "title" model), TextInput.onInput (Draft "title"), TextInput.disabled (busy model), TextInput.errorMaybe (Workplace.problem l "work-title" model) ]
                , projectField ctx model data
                , assigneePicker ctx model
                , DatePicker.view DueMsg [ DatePicker.settings ctx.settings, DatePicker.label (Copy.dueDate l), DatePicker.required, DatePicker.disabled (busy model), DatePicker.errorMaybe (Workplace.problem l "work-due" model) ] model.due
                ]
            , TextArea.view [ TextArea.settings ctx.settings, TextArea.label (Copy.description l), TextArea.value (field "description" model), TextArea.onInput (Draft "description"), TextArea.disabled (busy model) ]
            , TextArea.view [ TextArea.settings ctx.settings, TextArea.id "work-checklist", TextArea.errorMaybe (Workplace.problem l "work-checklist" model), TextArea.label (Copy.checklist l), TextArea.required, TextArea.value (Workplace.checklist l model), TextArea.onInput (Draft "checklist"), TextArea.disabled (busy model) ]
            , Segmented.view [ Segmented.settings ctx.settings, Segmented.label (Copy.priority l), Segmented.options (List.map (\s -> Segmented.option s (Copy.priorityName l s)) [ "normal", "high", "urgent" ]), Segmented.selected (field "priority" model), Segmented.onChange (Draft "priority"), Segmented.disabled (busy model) ]
            , Button.view [ Button.settings ctx.settings, Button.primary, Button.submit, Button.loading (busy model) ] (Copy.create l)
            , if placeOf model == InForm then
                outcome ctx model

              else
                Html.text ""
            ]
        ]


assigneePicker : Context -> Model -> Html Msg
assigneePicker ctx model =
    let
        l =
            Context.locale ctx
    in
    Select.view AssigneeMsg [ Select.settings ctx.settings, Select.label (Copy.assignee l), Select.required, Select.serverSearch, Select.remote model.options, Select.onRetry RetryPeople, Select.disabled (busy model), Select.placeholder (Copy.findPerson l), Select.errorMaybe (Workplace.problem l "work-assignee" model) ] model.assignee


taskPage : Context -> Model -> Snapshot -> Html Msg
taskPage ctx model data =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.row [ Layout.wrap, Layout.gap 3, Layout.alignEnd ]
            [ TextInput.view [ TextInput.settings ctx.settings, TextInput.id "work-search", TextInput.label (Copy.searchLabel l), TextInput.value model.query, TextInput.onInput Query, TextInput.onEnter Reload ]
            , Button.view [ Button.settings ctx.settings, Button.onClick Reload ] (Copy.search l)
            , Checkbox.view [ Checkbox.label (Copy.mine l), Checkbox.checked model.mine, Checkbox.onCheck Mine ]
            , if model.project == "" then
                Html.text ""

              else
                Button.view [ Button.settings ctx.settings, Button.onClick (SetProject "") ] (Copy.clearProject l model.project)
            ]
        , if Tabs.active model.tabs == Approvals then
            Text.secondary (Copy.reviewHelp l)

          else
            Segmented.view
                [ Segmented.settings ctx.settings
                , Segmented.label (Copy.statusLabel l)
                , Segmented.options
                    (List.map
                        (\s ->
                            Segmented.option s (Copy.statusName l s)
                        )
                        [ "", "todo", "in-progress", "review", "done", "rejected" ]
                    )
                , Segmented.selected model.status
                , Segmented.onChange Status
                ]
        , Table.view TableMsg
            [ Table.settings ctx.settings
            , Table.ariaLabel (Copy.tableLabel l)
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.server { total = Just data.total }
            , Table.remote (Remote.map .tasks model.data)
            , Table.onRetry Reload
            , Table.pageSizes [ 25 ]
            , Table.densityToggle
            , Table.columns
                [ Table.text (Table.columnId "id") (Copy.id l) .id [ Table.unsortable, Table.width 120 ]
                , Table.text (Table.columnId "title") (Copy.task l) .title [ Table.wrap ]
                , Table.text (Table.columnId "assignee") (Copy.assignee l) .assignee []
                , Table.text (Table.columnId "project") (Copy.project l) .project []
                , Table.text (Table.columnId "due") (Copy.due l) (.due >> shownDate l) [ Table.width 110 ]
                , Table.text (Table.columnId "status") (Copy.status l) (.status >> Copy.statusName l) [ Table.width 130 ]
                , Table.text (Table.columnId "priority") (Copy.priority l) (.priority >> Copy.priorityName l) [ Table.width 105 ]
                , Table.actions (Table.columnId "actions") (Copy.actions l) (\task -> [ Button.view [ Button.settings ctx.settings, Button.small, Button.id ("work-open-" ++ task.id), Button.onClick (Open task.id) ] (Copy.openTask l) ]) [ Table.width 150, Table.pinnedEnd ]
                ]
            ]
            (Table.setPage (model.page + 1) model.table)
        , Workplace.openTask model data |> Maybe.map (taskCard ctx model data) |> Maybe.withDefault (Html.text "")
        ]


pager : Context -> Int -> Int -> Html Msg
pager ctx page total =
    let
        l =
            Context.locale ctx
    in
    Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
        [ Button.view [ Button.settings ctx.settings, Button.disabled (page <= 0), Button.onClick (Page (page - 1)) ] (Copy.previousPage l)
        , Text.secondary (Copy.pageOf l (page + 1) total)
        , Button.view [ Button.settings ctx.settings, Button.disabled ((page + 1) * 25 >= total), Button.onClick (Page (page + 1)) ] (Copy.nextPage l)
        ]


taskCard : Context -> Model -> Snapshot -> Task -> Html Msg
taskCard ctx model data task =
    let
        l =
            Context.locale ctx
    in
    Card.view
        [ Card.id ("work-task-" ++ task.id)
        , Card.title task.title
        , Card.subtitle (Copy.taskLine l task.id task.project (shownDate l task.due))
        , Card.actions
            [ Badge.view [ Badge.settings ctx.settings ] (Copy.statusName l task.status)
            , Badge.view [ Badge.settings ctx.settings ] (Copy.priorityName l task.priority)
            , Button.view [ Button.settings ctx.settings, Button.onClick (Close task.id) ] (Copy.closeTask l)
            ]
        ]
        [ Text.secondary (Copy.assignedTo l task.assignee), taskDetail ctx model data task ]


taskDetail : Context -> Model -> Snapshot -> Task -> Html Msg
taskDetail ctx model data task =
    let
        l =
            Context.locale ctx

        canWork =
            data.role /= "auditor" && (manager data || data.me == task.assignee)

        editable =
            canWork && List.member task.status [ "todo", "in-progress" ]

        action label name =
            Button.view [ Button.settings ctx.settings, Button.onClick (Act task name), Button.ariaDisabled (busy model) ] label

        decision index roleName =
            let
                recorded =
                    List.drop index task.decisions |> List.head

                who =
                    recorded
                        |> Maybe.map .approver
                        |> Maybe.withDefault
                            (if data.role == roleName && data.me /= task.assignee && not (List.any (\d -> d.approver == data.me) task.decisions) then
                                data.me

                             else
                                roleName ++ "-approval-required"
                            )

                answer =
                    recorded
                        |> Maybe.map
                            (\d ->
                                (if d.decision == "approve" then
                                    ApprovalFlow.approved

                                 else
                                    ApprovalFlow.rejected
                                )
                                    { at = Date.posixFromIso d.at, comment = Just d.comment }
                            )
                        |> Maybe.withDefault ApprovalFlow.pending
            in
            ApprovalFlow.step
                (if index == 0 then
                    Copy.operations l

                 else
                    Copy.leadership l
                )
                ApprovalFlow.all
                (ApprovalFlow.approver who answer)
                []
    in
    Layout.stack [ Layout.gap 3 ]
        [ if placeOf model == InTask then
            outcome ctx model

          else
            Html.text ""
        , if List.any (\t -> t.id == task.id) data.tasks then
            Html.text ""

          else
            Text.secondary (Copy.leftList l (Copy.statusName l task.status))
        , case task.rejection of
            Just rejection ->
                Alert.view [ Alert.tone Theme.Warning, Alert.title (Copy.rejectedBy l rejection.approver (shownTime ctx rejection.at)), Alert.settings ctx.settings ] rejection.comment

            Nothing ->
                Html.text ""
        , Text.paragraph task.description
        , Layout.stack [] (List.indexedMap (\i item -> Checkbox.view [ Checkbox.id ("work-check-" ++ task.id ++ "-" ++ String.fromInt i), Checkbox.label item.title, Checkbox.checked item.done, Checkbox.disabled (not editable), Checkbox.readOnly (busy model), Checkbox.onCheck (Check task i) ]) task.checklist)
        , Layout.row [ Layout.gap 2, Layout.wrap ]
            (if editable then
                [ if task.status == "todo" then
                    action (Copy.start l) "start"

                  else
                    Html.text ""
                , Button.view [ Button.settings ctx.settings, Button.onClick (Act task "submit"), Button.ariaDisabled (busy model || not (List.all .done task.checklist)) ] (Copy.request l)
                ]

             else if canWork && task.status == "rejected" then
                [ action (Copy.reopen l) "reopen" ]

             else
                []
            )
        , if List.member task.status [ "todo", "in-progress" ] then
            Layout.stack [ Layout.id ("approval-" ++ task.id) ] [ Text.strong (Copy.notSubmitted l) ]

          else
            ApprovalFlow.view
                (\who ->
                    Avatar.entry
                        (if who == "manager-approval-required" then
                            Copy.independentManager l

                         else if who == "admin-approval-required" then
                            Copy.independentAdmin l

                         else
                            who
                        )
                )
                [ ApprovalFlow.viewer
                    (if task.status == "review" then
                        Just data.me

                     else
                        Nothing
                    )
                , ApprovalFlow.onApprove (Act task "approve")
                , ApprovalFlow.onReject (Act task "reject")
                , ApprovalFlow.deciding (busy model)
                , ApprovalFlow.id ("approval-" ++ task.id)
                , ApprovalFlow.settings ctx.settings
                ]
                (ApprovalFlow.flow [ decision 0 "manager", decision 1 "admin" ])
        , Text.secondary (Copy.twoDecisions l)
        , Layout.stack [] (List.map (\c -> Text.paragraph (c.author ++ " · " ++ shownTime ctx c.at ++ ": " ++ c.text)) task.comments)
        , if data.role == "auditor" then
            Text.secondary (Copy.auditor l)

          else
            Layout.stack []
                [ TextArea.view [ TextArea.settings ctx.settings, TextArea.id (Workplace.commentId task), TextArea.errorMaybe (Workplace.problem l (Workplace.commentId task) model), TextArea.label (Copy.comment l), TextArea.value (field ("comment-" ++ task.id) model), TextArea.onInput (Draft ("comment-" ++ task.id)), TextArea.disabled (busy model) ]
                , action (Copy.addComment l) "comment"
                ]
        , case task.event of
            Just event ->
                if event.gone then
                    Text.secondary (Copy.eventGone l)

                else
                    Layout.stack []
                        [ Badge.view [ Badge.settings ctx.settings, Badge.tone Theme.Success ] (Copy.scheduled l)
                        , if event.open then
                            Link.view [ Link.settings ctx.settings ]
                                (Link.internal (Route.href (Route.EventDetail { calendarId = task.calendarId, eventId = task.eventId, at = Nothing })))
                                (event.calendar ++ " · " ++ shownDate l event.date)

                          else
                            Text.secondary (Copy.eventElsewhere l)
                        , Button.view [ Button.settings ctx.settings, Button.href (Link.internal "#/") ] (Copy.viewCalendar l)
                        ]

            Nothing ->
                Html.text ""
        , if manager data && (Maybe.map .gone task.event |> Maybe.withDefault True) then
            Layout.stack []
                [ Select.view CalendarMsg [ Select.settings ctx.settings, Select.label (Copy.destination l), Select.options (List.map (\c -> Select.option c.id c.name) data.calendars), Select.disabled (busy model) ] model.calendar
                , Button.view [ Button.settings ctx.settings, Button.onClick (Act task "schedule"), Button.disabled (busy model || Select.value model.calendar == Nothing) ] (Copy.schedule l)
                ]

          else
            Html.text ""
        , if manager data && List.member task.status [ "todo", "in-progress", "rejected" ] then
            Layout.stack [] [ assigneePicker ctx model, action (Copy.reassign l) "reassign" ]

          else
            Html.text ""
        ]


employeePage : Context -> Model -> Snapshot -> Html Msg
employeePage ctx model data =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 3 ]
        [ TextInput.view [ TextInput.settings ctx.settings, TextInput.id "work-people-search", TextInput.label (Copy.searchPeopleLabel l), TextInput.value model.peopleQuery, TextInput.onInput PeopleQuery, TextInput.onEnter Reload ]
        , Button.view [ Button.settings ctx.settings, Button.onClick Reload ] (Copy.searchPeople l)
        , pager ctx model.page data.employeeTotal
        , Table.view EmployeeTableMsg
            [ Table.settings ctx.settings
            , Table.ariaLabel (Copy.directory l)
            , Table.rowId Ids.string .email
            , Table.remote (Remote.map .employees model.data)
            , Table.unpaged
            , Table.columns
                [ Table.text (Table.columnId "name") (Copy.employee l) .name [ Table.unsortable ]
                , Table.text (Table.columnId "email") (Copy.email l) .email [ Table.unsortable ]
                , Table.text (Table.columnId "department") (Copy.department l) .department [ Table.unsortable ]
                , Table.text (Table.columnId "role") (Copy.role l) (.role >> Copy.roleName l) [ Table.unsortable ]
                , Table.actions (Table.columnId "actions")
                    (Copy.actions l)
                    (\e ->
                        if data.role == "admin" && data.me /= e.email then
                            [ Button.view [ Button.settings ctx.settings, Button.small, Button.onClick (EditEmployee e) ] (Copy.editRole l) ]

                        else
                            []
                    )
                    []
                ]
            ]
            model.employeeTable
        , case model.editing of
            Nothing ->
                Html.text ""

            Just e ->
                Card.view [ Card.title (Copy.roleAndDepartment l e.name) ]
                    [ Segmented.view [ Segmented.settings ctx.settings, Segmented.label (Copy.orgRole l), Segmented.options (List.map (\s -> Segmented.option s (Copy.roleName l s)) [ "employee", "manager", "admin", "auditor" ]), Segmented.selected (field "role" model), Segmented.onChange (Draft "role"), Segmented.disabled (busy model) ]
                    , TextInput.view [ TextInput.settings ctx.settings, TextInput.label (Copy.department l), TextInput.value (field "department" model), TextInput.onInput (Draft "department"), TextInput.disabled (busy model) ]
                    , Button.view [ Button.settings ctx.settings, Button.primary, Button.onClick SaveEmployee, Button.loading (busy model) ] (Copy.saveEmployee l)
                    ]
        ]


projectPage : Context -> Snapshot -> Html Msg
projectPage ctx data =
    let
        l =
            Context.locale ctx
    in
    Layout.grid [ Layout.minColumn 250 ]
        (List.map
            (\p ->
                Card.view [ Card.title p.name ]
                    [ Layout.stack [ Layout.gap 2 ] [ Text.figure (Format.int l p.total), Text.secondary (Copy.projectLine l p.done p.review), Button.view [ Button.settings ctx.settings, Button.onClick (SetProject p.name) ] (Copy.openProject l) ] ]
            )
            data.projects
        )


auditPage : Context -> Snapshot -> Html Msg
auditPage ctx data =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.latest l), Card.subtitle (Copy.latestHelp l) ]
        (List.map (\a -> Layout.stack [] [ Text.strong a.action, Text.secondary (String.join " · " (List.filter ((/=) "") [ a.actor, shownTime ctx a.at, a.taskId ])), Layout.divider ]) data.audit)


{-| A date of the server ("2026-12-31") as the person reads dates; anything else as it is.
-}
shownDate : Locale -> String -> String
shownDate l iso =
    Date.fromIso iso |> Maybe.map (Format.date l) |> Maybe.withDefault iso


{-| A moment of the server in the person's zone.
-}
shownTime : Context -> String -> String
shownTime ctx iso =
    Date.posixFromIso iso |> Maybe.map (Format.dateTime (Context.locale ctx) ctx.zone) |> Maybe.withDefault iso
