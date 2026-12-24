module Workplace exposing (Model, Msg(..), Section(..), Snapshot, Task, busy, checklist, field, init, load, update, withClock)

{-| An independent Klar consumer: only generated public references were used.
The server owns permissions, SQL pages, versions and approval transitions.
-}

import Api
import Copy.Work as Copy
import Dict exposing (Dict)
import Json.Decode as D
import Json.Encode as E
import Klar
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
    , draft = Dict.fromList [ ( "priority", "normal" ) ]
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


{-| The lines of the checklist; until the person writes there, a start in their language.
-}
checklist : Locale -> Model -> String
checklist l model =
    Dict.get "checklist" model.draft |> Maybe.withDefault (Copy.checklistStart l)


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
                    (List.map (\key -> ( key, E.string (field key model) )) [ "title", "description", "project", "priority" ]
                        ++ [ ( "checklist", E.string (checklist l model) )
                           , ( "due", E.string (DatePicker.value model.due |> Maybe.map Date.toIso |> Maybe.withDefault "") )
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
                    Submission.finish ticket (result |> Result.map (\_ -> Copy.saved l) |> Result.mapError Submission.Failed) model.submission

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
