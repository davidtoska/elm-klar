module Page.Home exposing (Model, Msg, init, update, view)

{-| Home (screen 2). A block is built only when the person holds its permission, and each
block is its own `Remote` from its own endpoint (`/api/me/home/{part}`) with its own retry,
so one block can fail while the others draw. A number is a link to the list that proves
it, and every chart has a table with the same numbers beside it.
-}

import Api exposing (Failure)
import Api.Home as Home exposing (Activity, Company, Flow, MyBlock, Slice, TeamRow)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy.Leave as C
import Html exposing (Html)
import Klar.Avatar as Avatar
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Page.Directory
import Page.Home.Tiles as Tiles
import Route exposing (Route)
import Ui


type alias Model =
    { my : Remote MyBlock
    , team : Remote (List TeamRow)
    , company : Remote Company
    , headcount : Remote (List ( String, Int ))
    , flow : Remote (List Flow)
    , departments : Remote (List Slice)
    , activity : Remote (List Activity)
    , teamTable : Table.State Int
    , headcountTable : Table.State String
    , flowTable : Table.State String
    , departmentTable : Table.State Int
    }


type Part
    = My
    | Team
    | Company
    | Headcount
    | Flow
    | Departments
    | Activity


type Msg
    = GotMy (Result Failure MyBlock)
    | GotTeam (Result Failure (List TeamRow))
    | GotCompany (Result Failure Company)
    | GotHeadcount (Result Failure (List ( String, Int )))
    | GotFlow (Result Failure (List Flow))
    | GotDepartments (Result Failure (List Slice))
    | GotActivity (Result Failure (List Activity))
    | Retry Part
    | Refresh
    | TeamTableMsg Table.Msg
    | HeadcountTableMsg Table.Msg
    | FlowTableMsg Table.Msg
    | DepartmentTableMsg Table.Msg
    | OpenPerson TeamRow
    | PickSlice Int


{-| The permission each block needs: the same the server asks for.
-}
needs : Part -> String
needs part =
    case part of
        My ->
            "leave.request"

        Team ->
            "leave.viewTeam"

        Activity ->
            "audit.view"

        _ ->
            "reports.view"


parts : List Part
parts =
    [ My, Team, Company, Headcount, Flow, Departments, Activity ]


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        start =
            { my = Remote.NotAsked
            , team = Remote.NotAsked
            , company = Remote.NotAsked
            , headcount = Remote.NotAsked
            , flow = Remote.NotAsked
            , departments = Remote.NotAsked
            , activity = Remote.NotAsked
            , teamTable = Table.init "home-team"
            , headcountTable = Table.init "home-headcount-table"
            , flowTable = Table.init "home-flow-table"
            , departmentTable = Table.init "home-departments-table"
            }

        asked =
            List.filter (\part -> ctx.can (needs part)) parts
    in
    ( List.foldl (\part model -> setLoading part model) start asked
    , Cmd.batch (List.map (load ctx) asked)
    )


load : Context -> Part -> Cmd Msg
load ctx part =
    let
        lang =
            Ui.lang ctx
    in
    case part of
        My ->
            Home.fetch lang "me" Home.myDecoder GotMy

        Team ->
            Home.fetch lang "team" Home.teamDecoder GotTeam

        Company ->
            Home.fetch lang "company" Home.companyDecoder GotCompany

        Headcount ->
            Home.fetch lang "headcountByMonth" Home.headcountDecoder GotHeadcount

        Flow ->
            Home.fetch lang "hiresAndLeavers" Home.flowDecoder GotFlow

        Departments ->
            Home.fetch lang "byDepartment" Home.byDepartmentDecoder GotDepartments

        Activity ->
            Home.fetch lang "activity" Home.activityDecoder GotActivity


setLoading : Part -> Model -> Model
setLoading part model =
    case part of
        My ->
            { model | my = Remote.Loading }

        Team ->
            { model | team = Remote.Loading }

        Company ->
            { model | company = Remote.Loading }

        Headcount ->
            { model | headcount = Remote.Loading }

        Flow ->
            { model | flow = Remote.Loading }

        Departments ->
            { model | departments = Remote.Loading }

        Activity ->
            { model | activity = Remote.Loading }


{-| A retry keeps what the block shows and marks it busy.
-}
setRefreshing : Part -> Model -> Model
setRefreshing part model =
    case part of
        My ->
            { model | my = Remote.refresh model.my }

        Team ->
            { model | team = Remote.refresh model.team }

        Company ->
            { model | company = Remote.refresh model.company }

        Headcount ->
            { model | headcount = Remote.refresh model.headcount }

        Flow ->
            { model | flow = Remote.refresh model.flow }

        Departments ->
            { model | departments = Remote.refresh model.departments }

        Activity ->
            { model | activity = Remote.refresh model.activity }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    let
        settled next result =
            ( next, Cmd.none, Ui.expired result )
    in
    case msg of
        GotMy result ->
            settled { model | my = Ui.settle model.my result } result

        GotTeam result ->
            settled { model | team = Ui.settle model.team result } result

        GotCompany result ->
            settled { model | company = Ui.settle model.company result } result

        GotHeadcount result ->
            settled { model | headcount = Ui.settle model.headcount result } result

        GotFlow result ->
            settled { model | flow = Ui.settle model.flow result } result

        GotDepartments result ->
            settled { model | departments = Ui.settle model.departments result } result

        GotActivity result ->
            settled { model | activity = Ui.settle model.activity result } result

        Retry part ->
            ( setRefreshing part model, load ctx part, False )

        Refresh ->
            ( List.foldl setRefreshing model (List.filter (\part -> ctx.can (needs part)) parts)
            , Cmd.batch (List.map (load ctx) (List.filter (\part -> ctx.can (needs part)) parts))
            , False
            )

        TeamTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.teamTable
            in
            ( { model | teamTable = table }, Cmd.map TeamTableMsg cmd, False )

        HeadcountTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.headcountTable
            in
            ( { model | headcountTable = table }, Cmd.map HeadcountTableMsg cmd, False )

        FlowTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.flowTable
            in
            ( { model | flowTable = table }, Cmd.map FlowTableMsg cmd, False )

        DepartmentTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.departmentTable
            in
            ( { model | departmentTable = table }, Cmd.map DepartmentTableMsg cmd, False )

        OpenPerson person ->
            ( model, Nav.pushUrl ctx.key (Route.href (Route.Employee person.id)), False )

        PickSlice index ->
            let
                id =
                    Remote.toMaybe model.departments
                        |> Maybe.andThen (List.drop index >> List.head)
                        |> Maybe.map .id
                        |> Maybe.withDefault 0
            in
            ( model, Nav.pushUrl ctx.key (Page.Directory.address (departmentRule id)), False )


departmentRule : Int -> List Rule.Rule
departmentRule id =
    if id == 0 then
        []

    else
        [ Rule.is "department" (String.fromInt id) ]



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        shown part blocks =
            if ctx.can (needs part) then
                blocks

            else
                []

        personal =
            shown My [ myTimeOff ctx model, myTasks ctx model ]
                ++ shown My [ scheduled ctx model ]

        nothing =
            List.isEmpty personal && not (ctx.can "reports.view") && not (ctx.can "leave.viewTeam")
    in
    Layout.stack [ Layout.gap 6 ]
        ([ PageHeader.view
            [ PageHeader.title (t "Oversikt" "Home")
            , PageHeader.subtitle (t "Innlogget som " "Signed in as " ++ ctx.user.name)
            , PageHeader.actions [ Button.view [ Button.secondary, Button.id "home-refresh", Button.settings ctx.settings, Button.icon Icon.refresh, Button.onClick Refresh ] (t "Oppdater" "Refresh") ]
            ]
         ]
            ++ (if List.isEmpty personal then
                    []

                else
                    [ Layout.grid [ Layout.minColumn 340, Layout.gap 4 ] personal ]
               )
            ++ shown Team [ teamBlock ctx model ]
            ++ shown Company [ Tiles.view ctx { retry = Retry Company, company = model.company, tileLinks = tileLinks ctx } ]
            ++ (if ctx.can "reports.view" then
                    [ Layout.grid [ Layout.minColumn 420, Layout.gap 4 ] [ headcountCard ctx model, flowCard ctx model, departmentCard ctx model ] ]

                else
                    []
               )
            ++ shown Activity [ activityCard ctx model ]
            ++ (if nothing then
                    [ EmptyState.view
                        [ EmptyState.icon Icon.home
                        , EmptyState.title (t "Velkommen til People" "Welcome to People")
                        , EmptyState.actions [ Button.view [ Button.primary, Button.settings ctx.settings, Button.href (Link.internal (Route.href Route.Directory)) ] (t "Ansatte" "Directory") ]
                        , EmptyState.settings ctx.settings
                        ]
                    ]

                else
                    []
               )
        )


tileLinks : Context -> Tiles.Links
tileLinks _ =
    { headcount = Page.Directory.address [ Rule.isAnyOf "state" [ "active", "on_leave", "leaving" ] ]
    , leavers = Page.Directory.address [ Rule.isAnyOf "state" [ "leaving", "terminated" ] ]
    , joiners = \first today -> Page.Directory.address [ Rule.when "hireDate" Rule.Between [ first, today ] ]
    , requests = Route.href Route.LeaveRequests
    }



-- Personal blocks


myTimeOff : Context -> Model -> Html Msg
myTimeOff ctx model =
    let
        t =
            Ui.pick ctx

        lang =
            Ui.lang ctx
    in
    Card.view
        [ Card.id "block-my-leave"
        , Card.title (t "Mitt fravær" "My time off")
        , Card.actions [ Button.view [ Button.primary, Button.small, Button.id "home-request-leave", Button.settings ctx.settings, Button.href (Link.internal (Route.href Route.LeaveNew)) ] (t "Søk om fravær" "Request time off") ]
        ]
        (Ui.block ctx
            (Retry My)
            "home-my"
            model.my
            (\my ->
                [ Stat.view
                    [ Stat.id "tile-my-vacation"
                    , Stat.label (t "Feriedager igjen " "Vacation days left " ++ String.fromInt my.vacation.year)
                    , Stat.value (C.amount lang my.vacation.availableC)
                    , Stat.caption (t "Venter: " "Pending: " ++ C.amount lang my.vacation.pendingC)
                    , Stat.icon Icon.calendar
                    , Stat.href (Link.internal (Route.href Route.Leave))
                    , Stat.settings ctx.settings
                    ]
                , case my.nextLeave of
                    Just next ->
                        Link.view [ Link.settings ctx.settings ]
                            (Link.internal (Route.href (Route.LeaveRequest next.id)))
                            (t "Neste fravær: " "Next leave: " ++ C.kindName lang next.kind ++ ", " ++ C.dateRange lang next.startDate next.endDate ++ " (" ++ C.statusLabel lang next.status ++ ")")

                    Nothing ->
                        Text.muted (t "Ingen planlagt fravær." "No leave planned.")
                ]
            )
        )


myTasks : Context -> Model -> Html Msg
myTasks ctx model =
    let
        t =
            Ui.pick ctx
    in
    Card.view
        [ Card.id "block-my-tasks"
        , Card.title (t "Mine oppgaver" "My tasks")
        ]
        (Ui.block ctx
            (Retry My)
            "home-tasks"
            model.my
            (\my ->
                (if my.newHire then
                    [ Text.muted (t "Første arbeidsdag" "First day")
                    , DescriptionList.view [ DescriptionList.settings ctx.settings ]
                        (case my.firstDay of
                            Just day ->
                                [ DescriptionList.text (t "Startdato" "Start date") day.date
                                , DescriptionList.text (t "Leder" "Manager") day.managerName
                                , DescriptionList.text (t "Sted" "Location") day.location
                                ]

                            Nothing ->
                                []
                        )
                    ]

                 else
                    []
                )
                    ++ (if my.tasksTotal > 0 then
                            [ Progress.view
                                [ Progress.outOf my.tasksDone my.tasksTotal
                                , Progress.label (t "Introduksjon: " "Onboarding: " ++ String.fromInt my.tasksDone ++ "/" ++ String.fromInt my.tasksTotal)
                                , Progress.showValue
                                , Progress.settings ctx.settings
                                ]
                            ]

                        else
                            []
                       )
                    ++ (if List.isEmpty my.tasks then
                            [ Text.muted (t "Ingen åpne oppgaver." "No open tasks.") ]

                        else
                            [ ListItem.list [ ListItem.ariaLabel (t "Åpne oppgaver" "Open tasks"), ListItem.undivided ]
                                (List.map (\task -> ListItem.view [ ListItem.icon Icon.check, ListItem.secondary (t "Frist " "Due " ++ task.dueDate) ] task.title) my.tasks)
                            ]
                       )
            )
        )


scheduled : Context -> Model -> Html Msg
scheduled ctx model =
    let
        t =
            Ui.pick ctx
    in
    Card.view [ Card.id "block-my-changes", Card.title (t "Planlagte endringer" "My scheduled changes") ]
        (Ui.block ctx
            (Retry My)
            "home-changes"
            model.my
            (\my ->
                if List.isEmpty my.scheduled then
                    [ Text.muted (t "Ingen planlagte endringer." "No scheduled changes.") ]

                else
                    [ ListItem.list [ ListItem.ariaLabel (t "Planlagte endringer" "Scheduled changes"), ListItem.undivided ]
                        (List.map
                            (\change ->
                                ListItem.view [ ListItem.icon Icon.refresh, ListItem.secondary (change.effectiveFrom ++ " " ++ change.reason) ]
                                    (if change.kind == "pay" then
                                        t "Lønnsendring" "Pay change"

                                     else
                                        change.title
                                    )
                            )
                            my.scheduled
                        )
                    ]
            )
        )



-- My team


teamBlock : Context -> Model -> Html Msg
teamBlock ctx model =
    let
        t =
            Ui.pick ctx

        lang =
            Ui.lang ctx
    in
    Card.view [ Card.id "block-team", Card.title (t "Mitt team" "My team") ]
        [ Table.view TeamTableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.remote model.team
            , Table.columns
                [ Table.custom (Table.columnId "name") (t "Navn" "Name") (\r -> nameCell ctx r) [ Table.minWidth 200 ]
                , Table.text (Table.columnId "title") (t "Stilling" "Job title") .title [ Table.minWidth 160 ]
                , Table.status (Table.columnId "state") (t "Status" "Status") (\r -> ( Ui.statusTone r.state, stateLabel ctx r.state )) []
                , Table.text (Table.columnId "away") (t "Borte til" "Away until") (\r -> r.awayUntil) []
                , Table.text (Table.columnId "vacation") (t "Feriedager igjen" "Vacation days left") (\r -> C.amount lang r.vacationLeftC) [ Table.alignRight ]
                , Table.text (Table.columnId "review") (t "Neste vurderingssteg" "Next review step") (\r -> reviewStep ctx r.reviewStatus) []
                , Table.text (Table.columnId "probation") (t "Prøvetid slutter" "Probation ends") .probationEnd []
                ]
            , Table.onRowClick OpenPerson
            , Table.settings ctx.settings
            , Table.onRetry (Retry Team)
            , Table.ariaLabel (t "Mitt team" "My team")
            , Table.emptyState [ EmptyState.title (t "Du har ingen direkte rapporterende" "You have no direct reports") ]
            ]
            model.teamTable
        ]


nameCell : Context -> TeamRow -> Html Msg
nameCell ctx r =
    Layout.row [ Layout.gap 2, Layout.alignCenter ]
        [ Avatar.view [ Avatar.size Theme.Small, Avatar.decorative, Avatar.settings ctx.settings ] r.name
        , Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Employee r.id))) r.name
        ]


stateLabel : Context -> String -> String
stateLabel ctx state =
    case state of
        "on_leave" ->
            Ui.pick ctx "Permisjon" "On leave"

        "leaving" ->
            Ui.pick ctx "Slutter" "Leaving"

        "starting" ->
            Ui.pick ctx "Starter" "Starting"

        _ ->
            Ui.pick ctx "Aktiv" "Active"


reviewStep : Context -> String -> String
reviewStep ctx status =
    case status of
        "draft" ->
            Ui.pick ctx "Utkast" "Draft"

        "submitted" ->
            Ui.pick ctx "Levert" "Submitted"

        _ ->
            "-"



-- Charts and their tables


chartCard : Context -> { id : String, title : String, retry : Part } -> Remote a -> (a -> List (Html Msg)) -> Html Msg
chartCard ctx config remote content =
    Card.view [ Card.id config.id, Card.title config.title ] (Ui.block ctx (Retry config.retry) (config.id ++ "-body") remote content)


headcountCard : Context -> Model -> Html Msg
headcountCard ctx model =
    let
        t =
            Ui.pick ctx
    in
    chartCard ctx
        { id = "block-headcount", title = t "Ansatte per måned" "Headcount by month", retry = Headcount }
        model.headcount
        (\points ->
            [ Chart.line
                [ Chart.categories (List.map Tuple.first points)
                , Chart.hideLegend
                , Chart.id "chart-headcount"
                , Chart.ariaLabel (t "Ansatte per måned, siste 12 måneder" "Headcount by month, last 12 months")
                , Chart.emptyText (t "Ingen data" "No data")
                , Chart.settings ctx.settings
                ]
                [ Chart.series (t "Ansatte" "Employees") (List.map (Tuple.second >> toFloat) points) ]
            , Table.view HeadcountTableMsg
                [ Table.rowId Ids.string Tuple.first
                , Table.rowLabel Tuple.first
                , Table.remote (Remote.Loaded points)
                , Table.columns
                    [ Table.text (Table.columnId "month") (t "Måned" "Month") Tuple.first []
                    , Table.int (Table.columnId "value") (t "Ansatte" "Employees") Tuple.second [ Table.alignRight ]
                    ]
                , Table.settings ctx.settings
                , Table.ariaLabel (t "Ansatte per måned, tall" "Headcount by month, numbers")
                ]
                model.headcountTable
            ]
        )


flowCard : Context -> Model -> Html Msg
flowCard ctx model =
    let
        t =
            Ui.pick ctx
    in
    chartCard ctx
        { id = "block-flow", title = t "Nyansatte og avganger" "Hires and leavers", retry = Flow }
        model.flow
        (\points ->
            [ Chart.bar
                [ Chart.categories (List.map .month points)
                , Chart.id "chart-flow"
                , Chart.includeZero
                , Chart.ariaLabel (t "Nyansatte og avganger per måned" "Hires and leavers per month")
                , Chart.emptyText (t "Ingen data" "No data")
                , Chart.settings ctx.settings
                ]
                [ Chart.series (t "Nyansatte" "Hires") (List.map (.hires >> toFloat) points)
                , Chart.series (t "Avganger" "Leavers") (List.map (.leavers >> toFloat) points)
                ]
            , Table.view FlowTableMsg
                [ Table.rowId Ids.string .month
                , Table.rowLabel .month
                , Table.remote (Remote.Loaded points)
                , Table.columns
                    [ Table.text (Table.columnId "month") (t "Måned" "Month") .month []
                    , Table.int (Table.columnId "hires") (t "Nyansatte" "Hires") .hires [ Table.alignRight ]
                    , Table.int (Table.columnId "leavers") (t "Avganger" "Leavers") .leavers [ Table.alignRight ]
                    ]
                , Table.settings ctx.settings
                , Table.ariaLabel (t "Nyansatte og avganger, tall" "Hires and leavers, numbers")
                ]
                model.flowTable
            ]
        )


departmentCard : Context -> Model -> Html Msg
departmentCard ctx model =
    let
        t =
            Ui.pick ctx

        label slice =
            if slice.id == 0 then
                t "Andre" "Other"

            else
                slice.name
    in
    chartCard ctx
        { id = "block-departments", title = t "Ansatte per avdeling" "Headcount by department", retry = Departments }
        model.departments
        (\slices ->
            [ Chart.donut
                [ Chart.id "chart-departments"
                , Chart.centerCaption (t "ansatte" "employees")
                , Chart.ariaLabel (t "Ansatte per avdeling" "Headcount by department")
                , Chart.emptyText (t "Ingen data" "No data")
                , Chart.onSelect PickSlice
                , Chart.settings ctx.settings
                ]
                (List.map (\s -> Chart.segment (label s) (toFloat s.value)) slices)
            , Table.view DepartmentTableMsg
                [ Table.rowId Ids.int .id
                , Table.rowLabel label
                , Table.remote (Remote.Loaded slices)
                , Table.columns
                    [ Table.text (Table.columnId "name") (t "Avdeling" "Department") label []
                    , Table.int (Table.columnId "value") (t "Ansatte" "Employees") .value [ Table.alignRight ]
                    ]
                , Table.settings ctx.settings
                , Table.ariaLabel (t "Ansatte per avdeling, tall" "Headcount by department, numbers")
                ]
                model.departmentTable
            ]
        )



-- Latest activity


activityCard : Context -> Model -> Html Msg
activityCard ctx model =
    let
        t =
            Ui.pick ctx

        event a =
            Timeline.event ("activity-" ++ String.fromInt a.id) a.at a.summary
                |> Timeline.withAuthor a.actor
                |> withLink a

        withLink a =
            case a.entity of
                "employee" ->
                    Timeline.withHref (Route.href (Route.Employee a.entityId))

                "leave" ->
                    Timeline.withHref (Route.href (Route.LeaveRequest a.entityId))

                _ ->
                    identity
    in
    Card.view [ Card.id "block-activity", Card.title (t "Siste aktivitet" "Latest activity") ]
        [ Timeline.viewRemote
            [ Timeline.id "home-activity"
            , Timeline.ariaLabel (t "Siste aktivitet" "Latest activity")
            , Timeline.compact
            , Timeline.onRetry (Retry Activity)
            , Timeline.emptyTitle (t "Ingen aktivitet ennå" "No activity yet")
            , Timeline.settings ctx.settings
            ]
            (Remote.map (List.map event) model.activity)
        ]
