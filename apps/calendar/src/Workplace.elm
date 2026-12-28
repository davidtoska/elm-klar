module Workplace exposing (Model, Msg(..), Section(..), Snapshot, Task, busy, checklist, commentId, field, init, isNewProject, left, load, openTask, problem, update)

{-| An independent Klar consumer: only generated public references were used.
The server owns permissions, SQL pages, versions and approval transitions.
-}

import Api
import Copy.Work as Copy
import Dict exposing (Dict)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Api as KlarApi
import Klar.Autocomplete as Autocomplete
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Select as Select
import Klar.Table as Table
import Klar.Tabs as Tabs
import Url.Builder as Url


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
    , rejection : Maybe Decision
    , event : Maybe Event
    }


{-| The deadline in a calendar: `open` when the reader may see the event (only then its calendar and date are
told), `gone` when it was removed.
-}
type alias Event =
    { calendar : String, date : String, open : Bool, gone : Bool }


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
    , opened : Maybe Task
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
    , narrowed : Bool
    , acted : String
    , draft : Dict String String
    , newProject : Autocomplete.State String
    , problems : List ( String, Copy.Need )
    , due : DatePicker.State
    , assignee : Select.State String
    , personQuery : String
    , options : Remote (List (Select.Option String))
    , peopleTicket : Int
    , calendar : Select.State String
    , submission : Submission.State
    , lastWrite : Maybe ( String, E.Value )
    , keys : KlarApi.Keys
    , unanswered : Maybe { wish : String, body : E.Value }
    , editing : Maybe Employee
    , table : Table.State String
    , employeeTable : Table.State String
    }


{-| The page of one sign-in; the keys of its writes begin with the seed.
-}
init : String -> Model
init seed =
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
    , narrowed = False
    , acted = ""
    , draft = Dict.fromList [ ( "priority", "normal" ) ]
    , newProject = Autocomplete.init "work-project"
    , problems = []
    , due = DatePicker.init "work-due"
    , assignee = Select.init "work-assignee"
    , personQuery = ""
    , options = Remote.NotAsked
    , peopleTicket = 0
    , calendar = Select.init "work-calendar"
    , submission = Submission.init "work-save"
    , lastWrite = Nothing
    , keys = KlarApi.keys (seed ++ "-workplace")
    , unanswered = Nothing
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
    | Close String
    | NewProjectMsg (Autocomplete.Msg String)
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
    | Written Submission.Ticket (KlarApi.Reply ())
    | SubmissionMsg Submission.Msg
    | EditEmployee Employee
    | SaveEmployee
    | NoOp
    | Compose
    | TableMsg Table.Msg
    | EmployeeTableMsg Table.Msg


{-| The task the person has open: from the page of the list, or from beside it when its own change took it
out of what the filters let through.
-}
openTask : Model -> Snapshot -> Maybe Task
openTask model data =
    if model.selected == "" then
        Nothing

    else
        (data.tasks ++ List.filterMap identity [ data.opened ]) |> List.filter (\task -> task.id == model.selected) |> List.head


busy : Model -> Bool
busy model =
    Submission.status model.submission == FormLayout.Submitting || Remote.isRefreshing model.data


field : String -> Model -> String
field key model =
    Dict.get key model.draft |> Maybe.withDefault ""


{-| What the field with this id misses, since the last press of its button.
-}
problem : Locale -> String -> Model -> Maybe String
problem l id model =
    model.problems |> List.filter (\( key, _ ) -> key == id) |> List.head |> Maybe.map (Tuple.second >> Copy.needed l)


{-| The id of the comment field of a task.
-}
commentId : Task -> String
commentId task =
    "work-comment-" ++ task.id


commentOf : Task -> Model -> String
commentOf task model =
    String.trim (field ("comment-" ++ task.id) model)


{-| The project of the new task: one that exists when the name is that of one, however it is written.
-}
projectName : Model -> String
projectName model =
    let
        written =
            String.trim (Autocomplete.text model.newProject)
    in
    projectNames model
        |> List.filter (\name -> String.toLower name == String.toLower written)
        |> List.head
        |> Maybe.withDefault written


projectNames : Model -> List String
projectNames model =
    Remote.toMaybe model.data |> Maybe.map (.projects >> List.map .name) |> Maybe.withDefault []


isNewProject : Model -> Bool
isNewProject model =
    projectName model /= "" && not (List.member (projectName model) (projectNames model))


{-| Marks what is missing and puts the focus on the first of it, or writes.
-}
check : List ( String, Copy.Need, Bool ) -> (Model -> ( Model, Cmd Msg )) -> Model -> ( Model, Cmd Msg )
check rules go model =
    case
        List.filterMap
            (\( id, need, missing ) ->
                if missing then
                    Just ( id, need )

                else
                    Nothing
            )
            rules
    of
        [] ->
            go { model | problems = [] }

        (( first, _ ) :: _) as problems ->
            ( { model | problems = problems }, Klar.focus first NoOp )


settled : String -> Model -> Model
settled id model =
    { model | problems = List.filter (\( key, _ ) -> key /= id) model.problems }


{-| A write that is done leaves nothing behind that a second press would send again.
-}
cleared : Model -> Model
cleared model =
    case model.lastWrite of
        Just ( "/tasks", _ ) ->
            { model
                | draft = List.foldl Dict.remove model.draft [ "title", "description", "checklist" ]
                , newProject = Autocomplete.clear model.newProject
                , assignee = Select.clear model.assignee
                , due = DatePicker.setValue Nothing model.due
            }

        Just ( path, _ ) ->
            if String.startsWith "/tasks/" path then
                { model | draft = Dict.remove ("comment-" ++ String.dropLeft 7 path) model.draft }

            else
                -- What is stored now, for the check of the next save.
                { model | editing = Maybe.map (\e -> { e | role = field "role" model, department = String.trim (field "department" model) }) model.editing }

        Nothing ->
            model


{-| The lines of the checklist; until the person writes there, a start in their language.
-}
checklist : Locale -> Model -> String
checklist l model =
    Dict.get "checklist" model.draft |> Maybe.withDefault (Copy.checklistStart l)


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
                , Url.string "open" model.selected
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


{-| Another page is open: what was told about a write that is done is not told again.
-}
left : Model -> Model
left model =
    case Submission.status model.submission of
        FormLayout.Succeeded _ ->
            { model | submission = Submission.reset model.submission }

        _ ->
            model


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

        ( keys, cmd ) =
            case attempt.request of
                Just request ->
                    writeOf path body (D.succeed ()) (Written request.ticket) model.keys

                Nothing ->
                    ( model.keys, Cmd.none )
    in
    ( { model | submission = attempt.state, lastWrite = Just ( path, body ), keys = keys }
    , Cmd.batch [ Cmd.map SubmissionMsg attempt.cmd, cmd ]
    )


{-| A new task is made once, and a change of a task goes with its version. The role and the department of a
person are set as they shall be, whatever they were between two presses.
-}
writeOf : String -> E.Value -> D.Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
writeOf path =
    if path == employeesPath then
        Api.workplaceWriteAnew path

    else
        Api.workplaceWrite path


employeesPath : String
employeesPath =
    "/employees"


{-| The version is the one that was on the page when the action was first sent, until an answer comes: a comment
whose answer was lost is the same comment, also when the task has been read again since.
-}
taskWrite : Task -> String -> List ( String, E.Value ) -> Model -> ( Model, Cmd Msg )
taskWrite task action extras model =
    let
        path =
            "/tasks/" ++ task.id

        rest =
            ( "action", E.string action ) :: extras

        wish =
            path ++ E.encode 0 (E.object rest)

        body =
            case model.unanswered of
                Just open ->
                    if open.wish == wish then
                        open.body

                    else
                        E.object (( "version", E.int task.version ) :: rest)

                Nothing ->
                    E.object (( "version", E.int task.version ) :: rest)
    in
    if busy model then
        ( model, Cmd.none )

    else
        writeReady path body { model | acted = action, unanswered = Just { wish = wish, body = body } }


{-| Whether the server may have done what was asked, although no answer says so.
-}
leavesOpen : Result Problem () -> Bool
leavesOpen result =
    case result of
        Ok () ->
            False

        Err failure ->
            List.member (Remote.kind failure) [ Remote.network, Remote.timeout, Remote.server, Remote.unknown, Remote.unauthorized ]


update : Locale -> Msg -> Model -> ( Model, Cmd Msg )
update l msg model =
    case msg of
        Compose ->
            ( { model | tabs = Tabs.setActive Overview model.tabs }, Klar.focus "work-title" NoOp )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                ( next, request ) =
                    if Table.query table /= Table.query model.table then
                        load { model | table = table, page = Table.page table - 1, narrowed = True }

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
                let
                    next =
                        { model | data = Remote.settle model.data result, narrowed = False, acted = "" }

                    listed =
                        Remote.toMaybe next.data |> Maybe.map (.tasks >> List.any (\task -> task.id == model.selected)) |> Maybe.withDefault True

                    known =
                        Remote.toMaybe next.data |> Maybe.map (openTask model >> (/=) Nothing) |> Maybe.withDefault True
                in
                if model.selected /= "" && not known then
                    ( { next | selected = "" }, Klar.focus "work-data" NoOp )

                else if model.narrowed && not listed then
                    -- The person chose another list, and the focus is where it was chosen. A task that left the
                    -- list by its own change (started under "To do") stays open.
                    ( { next | selected = "" }, Cmd.none )

                else if List.member model.acted [ "start", "submit", "approve", "reject", "reopen", "schedule" ] then
                    -- The button that was pressed goes away with the step it took.
                    ( next, Klar.focus ("work-task-" ++ model.selected) NoOp )

                else
                    ( next, Cmd.none )

        TabMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                ( next, request ) =
                    load { model | tabs = tabs, page = 0, narrowed = True }
            in
            ( next, Cmd.batch [ Cmd.map TabMsg cmd, request ] )

        Query text ->
            ( { model | query = text, page = 0, narrowed = True }, Cmd.none )

        PeopleQuery text ->
            ( { model | peopleQuery = text, page = 0 }, Cmd.none )

        Status status ->
            load { model | status = status, page = 0, narrowed = True }

        SetProject project ->
            load { model | project = project, page = 0, tabs = Tabs.setActive Tasks model.tabs, narrowed = True }

        Mine value ->
            load { model | mine = value, page = 0, narrowed = True }

        Page page ->
            load { model | page = page, selected = "" }

        Open id ->
            -- The task stands below a list of 25 rows: the focus brings it into view.
            ( { model | selected = id, problems = [], assignee = Select.clear model.assignee }, Klar.focus ("work-task-" ++ id) NoOp )

        Close id ->
            ( { model | selected = "" }, Klar.focus ("work-open-" ++ id) NoOp )

        NewProjectMsg inner ->
            let
                ( newProject, cmd ) =
                    Autocomplete.update inner model.newProject

                next =
                    { model | newProject = newProject }
            in
            ( if Autocomplete.text newProject == Autocomplete.text model.newProject then
                next

              else
                settled "work-project" next
            , Cmd.map NewProjectMsg cmd
            )

        Draft key text ->
            ( settled ("work-" ++ key) { model | draft = Dict.insert key text model.draft, submission = Submission.edited key model.submission }, Cmd.none )

        DueMsg inner ->
            DatePicker.update inner model.due
                |> Tuple.mapBoth
                    (\due ->
                        if DatePicker.value due == DatePicker.value model.due then
                            { model | due = due }

                        else
                            settled "work-due" { model | due = due }
                    )
                    (Cmd.map DueMsg)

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
                , problems =
                    if Select.value assignee == Nothing then
                        model.problems

                    else
                        (settled "work-assignee" model).problems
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
            let
                items =
                    checklist l model |> String.lines |> List.filter (String.trim >> (/=) "") |> List.length
            in
            check
                [ ( "work-title", Copy.Title, String.trim (field "title" model) == "" )
                , ( "work-project", Copy.Project, projectName model == "" )
                , ( "work-assignee", Copy.Assignee, Select.value model.assignee == Nothing )
                , ( "work-due", Copy.Due, DatePicker.value model.due == Nothing )
                , ( "work-checklist", Copy.Checklist, items < 1 || items > 50 )
                ]
                (write "/tasks"
                    (E.object
                        (List.map (\key -> ( key, E.string (field key model) )) [ "title", "description", "priority" ]
                            ++ [ ( "project", E.string (projectName model) )
                               , ( "checklist", E.string (checklist l model) )
                               , ( "due", E.string (DatePicker.value model.due |> Maybe.map Date.toIso |> Maybe.withDefault "") )
                               , ( "assignee", E.string (Select.value model.assignee |> Maybe.withDefault "") )
                               ]
                        )
                    )
                )
                model

        Act task action ->
            check
                [ ( commentId task, Copy.Reason, action == "reject" && commentOf task model == "" )
                , ( commentId task, Copy.CommentText, action == "comment" && commentOf task model == "" )
                , ( "work-assignee", Copy.Assignee, action == "reassign" && Select.value model.assignee == Nothing )
                ]
                (taskWrite task
                    action
                    [ ( "comment", E.string (field ("comment-" ++ task.id) model) )
                    , ( "calendarId", E.string (Select.value model.calendar |> Maybe.withDefault "") )
                    , ( "assignee", E.string (Select.value model.assignee |> Maybe.withDefault "") )
                    ]
                )
                model

        Check task index done ->
            if (List.drop index task.checklist |> List.head |> Maybe.map .done) == Just done then
                ( model, Cmd.none )

            else
                taskWrite task "check" [ ( "index", E.int index ), ( "done", E.bool done ) ] model

        RetryWrite ->
            model.lastWrite |> Maybe.map (\( path, body ) -> write path body model) |> Maybe.withDefault ( model, Cmd.none )

        Written ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( submission, cmd ) =
                    Submission.finish ticket (result |> Result.map (\_ -> Copy.saved l) |> Result.mapError Submission.Failed) model.submission

                next =
                    { model
                        | submission = submission
                        , keys = keys
                        , unanswered =
                            if leavesOpen result then
                                model.unanswered

                            else
                                Nothing
                    }

                ( loaded, request ) =
                    if Result.toMaybe result == Just () then
                        load (cleared { next | narrowed = False })

                    else
                        ( { next | acted = "" }, Cmd.none )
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
                    write employeesPath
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


peopleRequest : String -> Int -> Cmd Msg
peopleRequest query ticket =
    Api.workplace "GET"
        ("/people" ++ Url.toQuery [ Url.string "q" query ])
        Nothing
        (D.field "items" (D.list employeeDecoder) |> D.map (List.filter (\e -> e.role /= "auditor") >> List.map (\e -> Select.option e.email e.name |> Select.withDescription (e.email ++ " · " ++ e.department))))
        (PeopleLoaded ticket)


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
        |> andMap (D.field "decisions" (D.list decisionDecoder))
        |> andMap (D.field "calendarId" D.string)
        |> andMap (D.field "eventId" D.string)
        |> andMap (D.field "version" D.int)
        |> andMap (D.maybe (D.field "rejection" decisionDecoder))
        |> andMap (D.maybe (D.field "event" (D.map4 Event (D.field "calendar" D.string) (D.field "date" D.string) (D.field "open" D.bool) (D.field "gone" D.bool))))


decisionDecoder : D.Decoder Decision
decisionDecoder =
    D.map4 Decision (D.field "approver" D.string) (D.field "decision" D.string) (D.field "comment" D.string) (D.field "at" D.string)


snapshotDecoder : D.Decoder Snapshot
snapshotDecoder =
    D.succeed Snapshot
        |> andMap (D.field "me" D.string)
        |> andMap (D.field "role" D.string)
        |> andMap (D.field "employees" (D.list employeeDecoder))
        |> andMap (D.field "employeeTotal" D.int)
        |> andMap (D.field "tasks" (D.list taskDecoder))
        |> andMap (D.maybe (D.field "opened" taskDecoder))
        |> andMap (D.field "total" D.int)
        |> andMap (D.field "page" D.int)
        |> andMap (D.field "stats" (D.dict D.int))
        |> andMap (D.field "projects" (D.list (D.map4 Project (D.field "name" D.string) (D.field "total" D.int) (D.field "done" D.int) (D.field "review" D.int))))
        |> andMap (D.field "audit" (D.list (D.map4 Audit (D.field "actor" D.string) (D.field "action" D.string) (D.field "taskId" D.string) (D.field "at" D.string))))
        |> andMap (D.field "calendars" (D.list (D.map2 Calendar (D.field "id" D.string) (D.field "name" D.string))))
