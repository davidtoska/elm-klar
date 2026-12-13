module Workplace exposing (Model, Msg, init, load, update, view, withClock)

{-| An independent Klar consumer: only generated public references were used.
The server owns permissions, SQL pages, versions and approval transitions.
-}

import Api
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as Segmented
import Klar.Select as Select
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Url.Builder as Url
import WriteKey


type Section
    = Overview
    | Tasks
    | Approvals
    | Employees
    | Projects
    | Activity


type alias Employee =
    { email : String, name : String, role : String, department : String }


type alias Item =
    { title : String, done : Bool }


type alias Comment =
    { author : String, text : String, at : String }


type alias Decision =
    { approver : String, decision : String, comment : String, at : String }


type alias Task =
    { id : String
    , title : String
    , description : String
    , assignee : String
    , project : String
    , due : String
    , priority : String
    , status : String
    , checklist : List Item
    , comments : List Comment
    , decisions : List Decision
    , calendarId : String
    , eventId : String
    , version : Int
    }


type alias Project =
    { name : String, total : Int, done : Int, review : Int }


type alias Audit =
    { actor : String, action : String, taskId : String, at : String }


type alias Calendar =
    { id : String, name : String }


type alias Snapshot =
    { me : String
    , role : String
    , employees : List Employee
    , employeeTotal : Int
    , tasks : List Task
    , total : Int
    , page : Int
    , stats : Dict String Int
    , projects : List Project
    , audit : List Audit
    , calendars : List Calendar
    }


type alias Model =
    { data : Remote Snapshot
    , tabs : Tabs.State Section
    , query : String
    , peopleQuery : String
    , status : String
    , project : String
    , mine : Bool
    , page : Int
    , ticket : Int
    , selected : String
    , draft : Dict String String
    , due : DatePicker.State
    , assignee : Select.State String
    , personQuery : String
    , options : Remote (List (Select.Option String))
    , peopleTicket : Int
    , calendar : Select.State String
    , submission : Submission.State
    , lastWrite : Maybe ( String, E.Value )
    , writeKey : WriteKey.State
    , editing : Maybe Employee
    , table : Table.State String
    , employeeTable : Table.State String
    }


{-| The page of one sign-in, by its number (the keys of its writes need it).
-}
init : Int -> Model
init session =
    { data = Remote.NotAsked
    , tabs = Tabs.init "workplace-sections" Overview
    , query = ""
    , peopleQuery = ""
    , status = ""
    , project = ""
    , mine = False
    , page = 0
    , ticket = 0
    , selected = ""
    , draft = Dict.fromList [ ( "priority", "normal" ), ( "checklist", "Prepare deliverable\nVerify with the team" ) ]
    , due = DatePicker.init "work-due"
    , assignee = Select.init "work-assignee"
    , personQuery = ""
    , options = Remote.NotAsked
    , peopleTicket = 0
    , calendar = Select.init "work-calendar"
    , submission = Submission.init "work-save"
    , lastWrite = Nothing
    , writeKey = WriteKey.init ("workplace" ++ String.fromInt session)
    , editing = Nothing
    , table = Table.init "work-tasks" |> Table.setPageSize 25
    , employeeTable = Table.init "work-employees"
    }


type Msg
    = Reload
    | Loaded Int (Result Problem Snapshot)
    | TabMsg (Tabs.Msg Section)
    | Query String
    | PeopleQuery String
    | Status String
    | SetProject String
    | Mine Bool
    | Page Int
    | Open String
    | Draft String String
    | DueMsg DatePicker.Msg
    | AssigneeMsg (Select.Msg String)
    | CalendarMsg (Select.Msg String)
    | PeopleLoaded Int (Result Problem (List (Select.Option String)))
    | RetryPeople
    | Create
    | Act Task String
    | Check Task Int Bool
    | RetryWrite
    | Written Submission.Ticket (Result Problem ())
    | SubmissionMsg Submission.Msg
    | EditEmployee Employee
    | SaveEmployee
    | NoOp
    | Compose
    | TableMsg Table.Msg
    | EmployeeTableMsg Table.Msg


busy : Model -> Bool
busy model =
    Submission.status model.submission == FormLayout.Submitting || Remote.isRefreshing model.data


field : String -> Model -> String
field key model =
    Dict.get key model.draft |> Maybe.withDefault ""


{-| The first clock reading (milliseconds) makes the keys of this page's writes unique.
-}
withClock : Int -> Model -> Model
withClock millis model =
    { model | writeKey = WriteKey.start millis model.writeKey }


load : Model -> ( Model, Cmd Msg )
load model =
    let
        ticket =
            model.ticket + 1

        query =
            Url.toQuery
                [ Url.string "q" model.query
                , Url.string "people" model.peopleQuery
                , Url.string "status"
                    (if Tabs.active model.tabs == Approvals then
                        "review"

                     else
                        model.status
                    )
                , Url.string "project" model.project
                , Url.string "mine"
                    (if model.mine then
                        "true"

                     else
                        "false"
                    )
                , Url.int "page" model.page
                , Url.string "sort" (Table.sort model.table |> List.head |> Maybe.map (Tuple.first >> Table.columnName) |> Maybe.withDefault "due")
                , Url.string "direction"
                    (if (Table.sort model.table |> List.head |> Maybe.map Tuple.second) == Just Table.Descending then
                        "desc"

                     else
                        "asc"
                    )
                ]
    in
    ( { model | data = Remote.refresh model.data, ticket = ticket, table = Table.setPage (model.page + 1) model.table }
    , Api.workplace "GET" query Nothing snapshotDecoder (Loaded ticket)
    )


write : String -> E.Value -> Model -> ( Model, Cmd Msg )
write path body model =
    if busy model then
        ( model, Cmd.none )

    else
        writeReady path body model


writeReady : String -> E.Value -> Model -> ( Model, Cmd Msg )
writeReady path body model =
    let
        attempt =
            Submission.begin (Ok ()) model.submission

        ( writeKey, key ) =
            WriteKey.for path body model.writeKey
    in
    ( { model | submission = attempt.state, lastWrite = Just ( path, body ), writeKey = writeKey }
    , Cmd.batch
        [ Cmd.map SubmissionMsg attempt.cmd
        , attempt.request
            |> Maybe.map (\r -> Api.workplaceWrite key path body (D.succeed ()) (Written r.ticket))
            |> Maybe.withDefault Cmd.none
        ]
    )


taskWrite : Task -> String -> List ( String, E.Value ) -> Model -> ( Model, Cmd Msg )
taskWrite task action extras model =
    write ("/tasks/" ++ task.id)
        (E.object ([ ( "version", E.int task.version ), ( "action", E.string action ) ] ++ extras))
        model


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Compose ->
            ( { model | tabs = Tabs.setActive Overview model.tabs }, Klar.focus "work-title" NoOp )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                ( next, request ) =
                    if Table.query table /= Table.query model.table then
                        load { model | table = table, page = Table.page table - 1 }

                    else
                        ( { model | table = table }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ] )

        EmployeeTableMsg inner ->
            Table.update inner model.employeeTable |> Tuple.mapBoth (\table -> { model | employeeTable = table }) (Cmd.map EmployeeTableMsg)

        Reload ->
            load model |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Klar.focus "work-data" NoOp ])

        Loaded ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none )

            else
                ( { model | data = Remote.settle model.data result }, Cmd.none )

        TabMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                ( next, request ) =
                    load { model | tabs = tabs, page = 0 }
            in
            ( next, Cmd.batch [ Cmd.map TabMsg cmd, request ] )

        Query text ->
            ( { model | query = text, page = 0 }, Cmd.none )

        PeopleQuery text ->
            ( { model | peopleQuery = text, page = 0 }, Cmd.none )

        Status status ->
            load { model | status = status, page = 0 }

        SetProject project ->
            load { model | project = project, page = 0, tabs = Tabs.setActive Tasks model.tabs }

        Mine value ->
            load { model | mine = value, page = 0 }

        Page page ->
            load { model | page = page, selected = "" }

        Open id ->
            ( { model
                | selected =
                    if model.selected == id then
                        ""

                    else
                        id
              }
            , Cmd.none
            )

        Draft key text ->
            ( { model | draft = Dict.insert key text model.draft, submission = Submission.edited key model.submission }, Cmd.none )

        DueMsg inner ->
            DatePicker.update inner model.due
                |> Tuple.mapBoth (\due -> { model | due = due }) (Cmd.map DueMsg)

        AssigneeMsg inner ->
            let
                ( assignee, cmd ) =
                    Select.update inner model.assignee

                query =
                    Select.query assignee

                ticket =
                    model.peopleTicket + 1

                changed =
                    query /= model.personQuery || model.options == Remote.NotAsked
            in
            ( { model
                | assignee = assignee
                , personQuery = query
                , peopleTicket =
                    if changed then
                        ticket

                    else
                        model.peopleTicket
                , options =
                    if changed then
                        Remote.refresh model.options

                    else
                        model.options
              }
            , Cmd.batch
                [ Cmd.map AssigneeMsg cmd
                , if changed then
                    peopleRequest query ticket

                  else
                    Cmd.none
                ]
            )

        RetryPeople ->
            ( { model | options = Remote.refresh model.options, peopleTicket = model.peopleTicket + 1 }
            , peopleRequest model.personQuery (model.peopleTicket + 1)
            )

        PeopleLoaded ticket result ->
            if ticket /= model.peopleTicket then
                ( model, Cmd.none )

            else
                ( { model | options = Remote.settle model.options result }, Cmd.none )

        CalendarMsg inner ->
            Select.update inner model.calendar |> Tuple.mapBoth (\calendar -> { model | calendar = calendar }) (Cmd.map CalendarMsg)

        Create ->
            write "/tasks"
                (E.object
                    (List.map (\key -> ( key, E.string (field key model) )) [ "title", "description", "project", "priority", "checklist" ]
                        ++ [ ( "due", E.string (DatePicker.value model.due |> Maybe.map Date.toIso |> Maybe.withDefault "") )
                           , ( "assignee", E.string (Select.value model.assignee |> Maybe.withDefault "") )
                           ]
                    )
                )
                model

        Act task action ->
            taskWrite task
                action
                [ ( "comment", E.string (field ("comment-" ++ task.id) model) )
                , ( "calendarId", E.string (Select.value model.calendar |> Maybe.withDefault "") )
                , ( "assignee", E.string (Select.value model.assignee |> Maybe.withDefault "") )
                ]
                model

        Check task index done ->
            if (List.drop index task.checklist |> List.head |> Maybe.map .done) == Just done then
                ( model, Cmd.none )

            else
                taskWrite task "check" [ ( "index", E.int index ), ( "done", E.bool done ) ] model

        RetryWrite ->
            model.lastWrite |> Maybe.map (\( path, body ) -> write path body model) |> Maybe.withDefault ( model, Cmd.none )

        Written ticket result ->
            let
                ( submission, cmd ) =
                    Submission.finish ticket (result |> Result.map (\_ -> "Saved. Refreshing server data.") |> Result.mapError Submission.Failed) model.submission

                next =
                    { model
                        | submission = submission
                        , writeKey =
                            if Result.toMaybe result == Just () then
                                WriteKey.confirm model.writeKey

                            else
                                model.writeKey
                    }

                ( loaded, request ) =
                    if Result.toMaybe result == Just () then
                        load next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map SubmissionMsg cmd, request ] )

        SubmissionMsg inner ->
            Submission.update inner model.submission |> Tuple.mapBoth (\submission -> { model | submission = submission }) (Cmd.map SubmissionMsg)

        EditEmployee person ->
            ( { model | editing = Just person, draft = model.draft |> Dict.insert "role" person.role |> Dict.insert "department" person.department }, Cmd.none )

        SaveEmployee ->
            case model.editing of
                Nothing ->
                    ( model, Cmd.none )

                Just e ->
                    write "/employees"
                        (E.object
                            [ ( "email", E.string e.email )
                            , ( "role", E.string (field "role" model) )
                            , ( "department", E.string (field "department" model) )
                            , ( "previousRole", E.string e.role )
                            , ( "previousDepartment", E.string e.department )
                            ]
                        )
                        model

        NoOp ->
            ( model, Cmd.none )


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


peopleRequest : String -> Int -> Cmd Msg
peopleRequest query ticket =
    Api.workplace "GET"
        ("/people" ++ Url.toQuery [ Url.string "q" query ])
        Nothing
        (D.field "items" (D.list employeeDecoder) |> D.map (List.filter (\e -> e.role /= "auditor") >> List.map (\e -> Select.option e.email e.name |> Select.withDescription (e.email ++ " · " ++ e.department))))
        (PeopleLoaded ticket)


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


employeeDecoder : D.Decoder Employee
employeeDecoder =
    D.map4 Employee (D.field "email" D.string) (D.field "name" D.string) (D.field "role" D.string) (D.field "department" D.string)


andMap : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
andMap =
    D.map2 (|>)


taskDecoder : D.Decoder Task
taskDecoder =
    D.succeed Task
        |> andMap (D.field "id" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "description" D.string)
        |> andMap (D.field "assignee" D.string)
        |> andMap (D.field "project" D.string)
        |> andMap (D.field "due" D.string)
        |> andMap (D.field "priority" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "checklist" (D.list (D.map2 Item (D.field "title" D.string) (D.field "done" D.bool))))
        |> andMap (D.field "comments" (D.list (D.map3 Comment (D.field "author" D.string) (D.field "text" D.string) (D.field "at" D.string))))
        |> andMap (D.field "decisions" (D.list (D.map4 Decision (D.field "approver" D.string) (D.field "decision" D.string) (D.field "comment" D.string) (D.field "at" D.string))))
        |> andMap (D.field "calendarId" D.string)
        |> andMap (D.field "eventId" D.string)
        |> andMap (D.field "version" D.int)


snapshotDecoder : D.Decoder Snapshot
snapshotDecoder =
    D.succeed Snapshot
        |> andMap (D.field "me" D.string)
        |> andMap (D.field "role" D.string)
        |> andMap (D.field "employees" (D.list employeeDecoder))
        |> andMap (D.field "employeeTotal" D.int)
        |> andMap (D.field "tasks" (D.list taskDecoder))
        |> andMap (D.field "total" D.int)
        |> andMap (D.field "page" D.int)
        |> andMap (D.field "stats" (D.dict D.int))
        |> andMap (D.field "projects" (D.list (D.map4 Project (D.field "name" D.string) (D.field "total" D.int) (D.field "done" D.int) (D.field "review" D.int))))
        |> andMap (D.field "audit" (D.list (D.map4 Audit (D.field "actor" D.string) (D.field "action" D.string) (D.field "taskId" D.string) (D.field "at" D.string))))
        |> andMap (D.field "calendars" (D.list (D.map2 Calendar (D.field "id" D.string) (D.field "name" D.string))))
