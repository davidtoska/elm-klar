module Workplace.View exposing (view)

{-| What the workplace page draws: the header, the tabs (overview, tasks, approvals,
employees, projects, audit trail) and the task detail with its approval flow. The state
and the requests are `Workplace`.
-}

import Dict
import Html exposing (Html)
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.DatePicker as DatePicker
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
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
import Workplace exposing (Model, Msg(..), Section(..), Snapshot, Task, busy, field)


view : Model -> Html Msg
view model =
    Layout.stack [ Layout.padding 6, Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title "Northstar · Company workspace", PageHeader.subtitle "People, projects and work — connected to your calendars." ]
        , Layout.row [ Layout.wrap, Layout.gap 2 ]
            [ if Remote.toMaybe model.data |> Maybe.map manager |> Maybe.withDefault False then
                Button.view [ Button.primary, Button.onClick Compose ] "Assign task"

              else
                Html.text ""
            , Button.view [ Button.onClick Reload, Button.ariaDisabled (busy model) ] "Refresh data"
            , Button.view [ Button.href (Link.internal "#/") ] "Open calendar"
            , Button.view [ Button.href (Link.internal "#/invitations") ] "My invitations"
            ]

        -- klar-lint: verified the submission only reports the result of the write buttons above; there is no field a problem could belong to, so there is nothing for a summary to list
        , Submission.view [ FormLayout.onRetry RetryWrite ] model.submission
        , Layout.stack []
            (RemoteView.view [ RemoteView.id "work-data", RemoteView.onRetry Reload ]
                model.data
                (\data ->
                    [ Text.secondary ("Signed in as " ++ data.me ++ " · " ++ data.role)
                    , Tabs.view TabMsg
                        [ Tabs.ariaLabel "Company workspace sections"
                        , Tabs.tabs
                            [ Tabs.tab Overview "Overview" |> Tabs.withPanel (\_ -> overview model data)
                            , Tabs.tab Tasks "Tasks" |> Tabs.withPanel (\_ -> taskPage model data)
                            , Tabs.tab Approvals "Approvals" |> Tabs.withPanel (\_ -> taskPage model data)
                            , Tabs.tab Employees "Employees" |> Tabs.withPanel (\_ -> employeePage model data)
                            , Tabs.tab Projects "Projects" |> Tabs.withPanel (\_ -> projectPage data)
                            , Tabs.tab Activity "Audit trail" |> Tabs.withPanel (\_ -> auditPage data)
                            ]
                        ]
                        model.tabs
                    ]
                )
            )
        ]


overview : Model -> Snapshot -> Html Msg
overview model data =
    Layout.stack [ Layout.gap 4 ]
        [ Layout.grid [ Layout.minColumn 170 ]
            (List.map (\( key, label ) -> Card.view [ Card.title label ] [ Text.figure (Dict.get key data.stats |> Maybe.withDefault 0 |> String.fromInt) ])
                [ ( "employees", "Employees" ), ( "tasks", "Work items" ), ( "review", "Awaiting approval" ), ( "done", "Completed" ), ( "mine", "My open tasks" ) ]
            )
        , Card.view [ Card.title "A working company, at demonstration scale" ]
            [ Text.paragraph ((Dict.get "employees" data.stats |> Maybe.withDefault 0 |> String.fromInt) ++ " employees · " ++ (Dict.get "tasks" data.stats |> Maybe.withDefault 0 |> String.fromInt) ++ " work items · " ++ String.fromInt (List.length data.projects) ++ " projects. Search across the company or open a project to focus on its work.")
            , Text.paragraph "Managers assign work and schedule deadline events with invitations. Assignees complete checklists and request approval. An independent manager approves operations, then an administrator approves leadership. Rejection includes a reason and can be reopened."
            , Text.paragraph "Organization roles and calendar sharing are independent. An administrator still needs write access to a calendar to schedule into it. The audit trail records successful changes."
            ]
        , projectPage data
        , if manager data then
            createForm model

          else
            Text.secondary "Your role can inspect work; assignees can update their own work. Managers create and assign tasks."
        ]


manager : Snapshot -> Bool
manager data =
    data.role == "admin" || data.role == "manager"


createForm : Model -> Html Msg
createForm model =
    Card.view [ Card.title "Assign a work item" ]
        [ FormLayout.view [ FormLayout.onSubmit Create ]
            [ FormLayout.grid 2
                [ TextInput.view [ TextInput.id "work-title", TextInput.label "Task title", TextInput.required, TextInput.value (field "title" model), TextInput.onInput (Draft "title"), TextInput.disabled (busy model) ]
                , TextInput.view [ TextInput.id "work-project", TextInput.label "Project", TextInput.required, TextInput.value (field "project" model), TextInput.onInput (Draft "project"), TextInput.disabled (busy model) ]
                , assigneePicker model
                , DatePicker.view DueMsg [ DatePicker.label "Due date", DatePicker.required, DatePicker.disabled (busy model) ] model.due
                ]
            , TextArea.view [ TextArea.label "Description", TextArea.value (field "description" model), TextArea.onInput (Draft "description"), TextArea.disabled (busy model) ]
            , TextArea.view [ TextArea.label "Checklist — one item per line", TextArea.required, TextArea.value (field "checklist" model), TextArea.onInput (Draft "checklist"), TextArea.disabled (busy model) ]
            , Segmented.view [ Segmented.label "Priority", Segmented.options (List.map (\s -> Segmented.option s s) [ "normal", "high", "urgent" ]), Segmented.selected (field "priority" model), Segmented.onChange (Draft "priority"), Segmented.disabled (busy model) ]
            , Button.view [ Button.primary, Button.submit, Button.loading (busy model) ] "Create task"
            ]
        ]


assigneePicker : Model -> Html Msg
assigneePicker model =
    Select.view AssigneeMsg [ Select.label "Assignee", Select.required, Select.serverSearch, Select.remote model.options, Select.onRetry RetryPeople, Select.disabled (busy model), Select.placeholder "Search employees by name or email" ] model.assignee


taskPage : Model -> Snapshot -> Html Msg
taskPage model data =
    Layout.stack [ Layout.gap 3 ]
        [ Layout.row [ Layout.wrap, Layout.gap 3, Layout.alignEnd ]
            [ TextInput.view [ TextInput.id "work-search", TextInput.label "Search task title or ID", TextInput.value model.query, TextInput.onInput Query, TextInput.onEnter Reload ]
            , Button.view [ Button.onClick Reload ] "Search tasks"
            , Checkbox.view [ Checkbox.label "Assigned to me", Checkbox.checked model.mine, Checkbox.onCheck Mine ]
            , if model.project == "" then
                Html.text ""

              else
                Button.view [ Button.onClick (SetProject "") ] ("Clear project: " ++ model.project)
            ]
        , if Tabs.active model.tabs == Approvals then
            Text.secondary "Review queue: operations first, leadership second. You cannot approve your own work."

          else
            Segmented.view
                [ Segmented.label "Task status"
                , Segmented.options
                    (List.map
                        (\s ->
                            Segmented.option s
                                (if s == "" then
                                    "All"

                                 else
                                    s
                                )
                        )
                        [ "", "todo", "in-progress", "review", "done", "rejected" ]
                    )
                , Segmented.selected model.status
                , Segmented.onChange Status
                ]
        , Table.view TableMsg
            [ Table.ariaLabel "Company work items"
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.server { total = Just data.total }
            , Table.remote (Remote.map .tasks model.data)
            , Table.onRetry Reload
            , Table.pageSizes [ 25 ]
            , Table.densityToggle
            , Table.columns
                [ Table.text (Table.columnId "id") "ID" .id [ Table.unsortable ]
                , Table.text (Table.columnId "title") "Task" .title [ Table.wrap ]
                , Table.text (Table.columnId "assignee") "Assignee" .assignee []
                , Table.text (Table.columnId "project") "Project" .project []
                , Table.text (Table.columnId "due") "Due" .due []
                , Table.text (Table.columnId "status") "Status" .status []
                , Table.text (Table.columnId "priority") "Priority" .priority []
                , Table.actions (Table.columnId "actions") "Actions" (\task -> [ Button.view [ Button.small, Button.onClick (Open task.id) ] "Open task" ]) []
                ]
            ]
            (Table.setPage (model.page + 1) model.table)
        , data.tasks |> List.filter (\t -> t.id == model.selected) |> List.head |> Maybe.map (taskCard model data) |> Maybe.withDefault (Html.text "")
        ]


pager : Int -> Int -> Html Msg
pager page total =
    Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
        [ Button.view [ Button.disabled (page <= 0), Button.onClick (Page (page - 1)) ] "Previous page"
        , Text.secondary ("Page " ++ String.fromInt (page + 1) ++ " · " ++ String.fromInt total ++ " results · 25 per page")
        , Button.view [ Button.disabled ((page + 1) * 25 >= total), Button.onClick (Page (page + 1)) ] "Next page"
        ]


taskCard : Model -> Snapshot -> Task -> Html Msg
taskCard model data task =
    Card.view
        [ Card.title task.title
        , Card.subtitle (task.id ++ " · " ++ task.project ++ " · due " ++ task.due)
        , Card.actions
            [ Badge.view [] task.status
            , Badge.view [] task.priority
            , Button.view [ Button.onClick (Open task.id) ]
                (if model.selected == task.id then
                    "Close details"

                 else
                    "Open task"
                )
            ]
        ]
        ([ Text.secondary ("Assigned to " ++ task.assignee) ]
            ++ (if model.selected == task.id then
                    [ taskDetail model data task ]

                else
                    []
               )
        )


taskDetail : Model -> Snapshot -> Task -> Html Msg
taskDetail model data task =
    let
        canWork =
            data.role /= "auditor" && (manager data || data.me == task.assignee)

        editable =
            canWork && List.member task.status [ "todo", "in-progress" ]

        action label name =
            Button.view [ Button.onClick (Act task name), Button.ariaDisabled (busy model) ] label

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
                                    { at = Nothing, comment = Just d.comment }
                            )
                        |> Maybe.withDefault ApprovalFlow.pending
            in
            ApprovalFlow.step
                (if index == 0 then
                    "Operations manager"

                 else
                    "Leadership"
                )
                ApprovalFlow.all
                (ApprovalFlow.approver who answer)
                []
    in
    Layout.stack [ Layout.gap 3 ]
        [ Text.paragraph task.description
        , Layout.stack [] (List.indexedMap (\i item -> Checkbox.view [ Checkbox.id ("work-check-" ++ task.id ++ "-" ++ String.fromInt i), Checkbox.label item.title, Checkbox.checked item.done, Checkbox.disabled (not editable), Checkbox.readOnly (busy model), Checkbox.onCheck (Check task i) ]) task.checklist)
        , Layout.row [ Layout.gap 2, Layout.wrap ]
            (if editable then
                [ action "Start work" "start", Button.view [ Button.onClick (Act task "submit"), Button.ariaDisabled (busy model || not (List.all .done task.checklist)) ] "Request approval" ]

             else if canWork && task.status == "rejected" then
                [ action "Reopen for changes" "reopen" ]

             else
                []
            )
        , ApprovalFlow.view
            (\who ->
                Avatar.entry
                    (if who == "manager-approval-required" then
                        "Independent manager"

                     else if who == "admin-approval-required" then
                        "Independent administrator"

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
            ]
            (ApprovalFlow.flow [ decision 0 "manager", decision 1 "admin" ])
        , Text.secondary "Two independent decisions are required. A rejection reason uses the comment field below."
        , Layout.stack [] (List.map (\c -> Text.paragraph (c.author ++ " · " ++ c.at ++ " — " ++ c.text)) task.comments)
        , if data.role == "auditor" then
            Text.secondary "Auditor: read-only access"

          else
            Layout.stack []
                [ TextArea.view [ TextArea.label "Comment / rejection reason", TextArea.value (field ("comment-" ++ task.id) model), TextArea.onInput (Draft ("comment-" ++ task.id)), TextArea.disabled (busy model) ]
                , action "Add comment" "comment"
                ]
        , if task.eventId /= "" then
            Layout.stack [] [ Badge.view [ Badge.tone Theme.Success ] "Deadline scheduled; assignee invited", Text.mono (task.calendarId ++ " / " ++ task.eventId), Button.view [ Button.href (Link.internal "#/") ] "View calendar" ]

          else if manager data then
            Layout.stack []
                [ Select.view CalendarMsg [ Select.label "Destination calendar", Select.options (List.map (\c -> Select.option c.id c.name) data.calendars), Select.disabled (busy model) ] model.calendar
                , Button.view [ Button.onClick (Act task "schedule"), Button.disabled (busy model || Select.value model.calendar == Nothing) ] "Schedule deadline & invite assignee"
                ]

          else
            Html.text ""
        , if manager data && List.member task.status [ "todo", "in-progress", "rejected" ] then
            Layout.stack [] [ assigneePicker model, action "Reassign task" "reassign" ]

          else
            Html.text ""
        ]


employeePage : Model -> Snapshot -> Html Msg
employeePage model data =
    Layout.stack [ Layout.gap 3 ]
        [ TextInput.view [ TextInput.id "work-people-search", TextInput.label "Search employees, email or department", TextInput.value model.peopleQuery, TextInput.onInput PeopleQuery, TextInput.onEnter Reload ]
        , Button.view [ Button.onClick Reload ] "Search employees"
        , pager model.page data.employeeTotal
        , Table.view EmployeeTableMsg
            [ Table.ariaLabel "Employee directory"
            , Table.rowId Ids.string .email
            , Table.remote (Remote.map .employees model.data)
            , Table.unpaged
            , Table.columns
                [ Table.text (Table.columnId "name") "Employee" .name [ Table.unsortable ]
                , Table.text (Table.columnId "email") "Email" .email [ Table.unsortable ]
                , Table.text (Table.columnId "department") "Department" .department [ Table.unsortable ]
                , Table.text (Table.columnId "role") "Role" .role [ Table.unsortable ]
                , Table.actions (Table.columnId "actions")
                    "Actions"
                    (\e ->
                        if data.role == "admin" && data.me /= e.email then
                            [ Button.view [ Button.small, Button.onClick (EditEmployee e) ] "Edit role" ]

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
                Card.view [ Card.title ("Role and department · " ++ e.name) ]
                    [ Segmented.view [ Segmented.label "Organization role", Segmented.options (List.map (\s -> Segmented.option s s) [ "employee", "manager", "admin", "auditor" ]), Segmented.selected (field "role" model), Segmented.onChange (Draft "role"), Segmented.disabled (busy model) ]
                    , TextInput.view [ TextInput.label "Department", TextInput.value (field "department" model), TextInput.onInput (Draft "department"), TextInput.disabled (busy model) ]
                    , Button.view [ Button.primary, Button.onClick SaveEmployee, Button.loading (busy model) ] "Save employee"
                    ]
        ]


projectPage : Snapshot -> Html Msg
projectPage data =
    Layout.grid [ Layout.minColumn 250 ]
        (List.map
            (\p ->
                Card.view [ Card.title p.name ]
                    [ Layout.stack [ Layout.gap 2 ] [ Text.figure (String.fromInt p.total), Text.secondary (String.fromInt p.done ++ " completed · " ++ String.fromInt p.review ++ " in review"), Button.view [ Button.onClick (SetProject p.name) ] "Open project work" ] ]
            )
            data.projects
        )


auditPage : Snapshot -> Html Msg
auditPage data =
    Card.view [ Card.title "Latest 50 changes", Card.subtitle "Recorded in the same transaction as the change." ]
        (List.map (\a -> Layout.stack [] [ Text.strong a.action, Text.secondary (a.actor ++ " · " ++ a.at ++ " · " ++ a.taskId), Layout.divider ]) data.audit)
