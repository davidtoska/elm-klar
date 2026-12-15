module Page.Employee exposing (Model, Msg, Tab(..), init, overlays, showTab, update, view)

{-| The employee record: the pattern for a record page (README "Patterns").

  - Tabs are addresses: `/people/:id` (Overview), `/people/:id/job` (Job and pay) and
    `/people/:id/activity` (Activity). A tab press pushes the address; the router gives
    the same page model the new tab with `showTab`, so nothing loads twice.
  - The manager chain is the header's `Breadcrumbs`, nearest manager last.
  - A group the server left out is a "Restricted" row naming the permission
    (`Ui.restricted`), never an empty value.
  - "As today" facts and dated facts (records, scheduled changes) are separate sections.
  - Each tab loads what it shows the first time it is opened; a part that fails fails
    alone, with its own retry.

-}

import Api exposing (Failure, OnboardingTask, Page)
import Api.Employee exposing (Detail, Records, Report, TrailEntry, Viewing)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Copy.Employee as C
import Copy.Labels as Labels
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.AuditLog as AuditLog
import Klar.Badge as Badge
import Klar.Breadcrumbs as Breadcrumbs
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Menu as Menu
import Klar.Money as Money
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.EmployeeTerminate as Terminate
import Route
import Ui


type Tab
    = Overview
    | JobPay
    | Activity


type alias Model =
    { id : Int
    , tabs : Tabs.State Tab
    , detail : Remote Detail
    , records : Remote Records
    , reports : Remote (List Report)
    , trail : Remote (Page TrailEntry)
    , seen : Remote (List Viewing)
    , tasks : Remote (List OnboardingTask)
    , jobTable : Table.State Int
    , payTable : Table.State Int
    , writes : Api.Writes
    , notice : Maybe String
    , menu : Menu.State
    , terminate : Terminate.Model
    }


type Msg
    = GotDetail (Result Failure Detail)
    | GotRecords (Result Failure Records)
    | GotReports (Result Failure (List Report))
    | GotTrail (Result Failure (Page TrailEntry))
    | GotSeen (Result Failure (List Viewing))
    | GotTasks (Result Failure (List OnboardingTask))
    | TabsMsg (Tabs.Msg Tab)
    | JobTableMsg Table.Msg
    | PayTableMsg Table.Msg
    | Refresh
    | RetryRecords
    | RetryReports
    | RetryActivity
    | RetryTasks
    | ToggleTask OnboardingTask Bool
    | TaskSaved (Result Failure OnboardingTask)
    | DismissNotice
    | MenuMsg Menu.Msg
    | Go Route.Route
    | AskTerminate
    | TerminateMsg Terminate.Msg
    | CancelScheduled String Int
    | Cancelled (Result Failure ())


init : Context -> Int -> Tab -> ( Model, Cmd Msg )
init ctx id tab =
    let
        model =
            { id = id
            , tabs = Tabs.init ("employee-tabs-" ++ String.fromInt id) tab
            , detail = Remote.Loading
            , records = Remote.NotAsked
            , reports = Remote.NotAsked
            , trail = Remote.NotAsked
            , seen = Remote.NotAsked
            , tasks = Remote.NotAsked
            , jobTable = Table.init "job-records"
            , payTable = Table.init "pay-records"
            , writes = Api.noWrites
            , notice = Nothing
            , menu = Menu.init ("employee-actions-" ++ String.fromInt id)
            , terminate = Terminate.init id
            }
    in
    ( model, get ctx (path id) Api.Employee.detailDecoder GotDetail )


{-| The router opened another tab of the same employee: keep what is loaded.
-}
showTab : Context -> Tab -> Model -> ( Model, Cmd Msg )
showTab ctx tab model =
    loadTab ctx { model | tabs = Tabs.setActive tab model.tabs }


path : Int -> String
path id =
    "/api/employees/" ++ String.fromInt id


get : Context -> String -> Decoder a -> (Result Failure a -> Msg) -> Cmd Msg
get ctx url decoder toMsg =
    Api.get (Ui.lang ctx) url decoder toMsg


{-| Whether the viewer may read the trail and the access log: one's own record, or
`audit.view` (the server's rule).
-}
seesActivity : Context -> Model -> Bool
seesActivity ctx model =
    ctx.user.employeeId == model.id || ctx.can "audit.view"


seesRecords : Detail -> Bool
seesRecords detail =
    detail.access.employment /= "none" || detail.access.compensation /= "none"


{-| Starts the requests of the open tab that have not been made yet.
-}
loadTab : Context -> Model -> ( Model, Cmd Msg )
loadTab ctx model =
    case Remote.toMaybe model.detail of
        Nothing ->
            ( model, Cmd.none )

        Just detail ->
            let
                wantRecords =
                    seesRecords detail && model.records == Remote.NotAsked

                ( m1, c1 ) =
                    if wantRecords then
                        ( { model | records = Remote.Loading }, get ctx (path model.id ++ "/records") Api.Employee.recordsDecoder GotRecords )

                    else
                        ( model, Cmd.none )
            in
            case Tabs.active model.tabs of
                Overview ->
                    let
                        ( m2, c2 ) =
                            if m1.reports == Remote.NotAsked then
                                ( { m1 | reports = Remote.Loading }, get ctx (path model.id ++ "/reports") Api.Employee.reportsDecoder GotReports )

                            else
                                ( m1, Cmd.none )

                        ( m3, c3 ) =
                            if Api.Employee.seesPersonal detail && m2.tasks == Remote.NotAsked then
                                ( { m2 | tasks = Remote.Loading }, get ctx (path model.id ++ "/onboarding") Api.onboardingDecoder GotTasks )

                            else
                                ( m2, Cmd.none )
                    in
                    ( m3, Cmd.batch [ c1, c2, c3 ] )

                JobPay ->
                    ( m1, c1 )

                Activity ->
                    if seesActivity ctx m1 && m1.trail == Remote.NotAsked then
                        ( { m1 | trail = Remote.Loading, seen = Remote.Loading }
                        , Cmd.batch
                            [ c1
                            , get ctx (path model.id ++ "/trail?pageSize=100") Api.Employee.trailPageDecoder GotTrail
                            , get ctx (path model.id ++ "/access-log") Api.Employee.accessLogDecoder GotSeen
                            ]
                        )

                    else
                        ( m1, c1 )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    let
        plain ( m, c ) =
            ( m, c, False )
    in
    case msg of
        GotDetail result ->
            let
                ( next, cmd ) =
                    loadTab ctx { model | detail = Ui.settle model.detail result }
            in
            ( next, cmd, Ui.expired result )

        GotRecords result ->
            ( { model | records = Ui.settle model.records result }, Cmd.none, Ui.expired result )

        GotReports result ->
            ( { model | reports = Ui.settle model.reports result }, Cmd.none, Ui.expired result )

        GotTrail result ->
            ( { model | trail = Ui.settle model.trail result }, Cmd.none, Ui.expired result )

        GotSeen result ->
            ( { model | seen = Ui.settle model.seen result }, Cmd.none, Ui.expired result )

        GotTasks result ->
            ( { model | tasks = Ui.settle model.tasks result }, Cmd.none, Ui.expired result )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                route =
                    routeOf model.id (Tabs.active tabs)
            in
            ( { model | tabs = tabs }
            , Cmd.batch
                [ Cmd.map TabsMsg cmd
                , if Tabs.active tabs /= Tabs.active model.tabs then
                    Nav.pushUrl ctx.key (Route.toPath route)

                  else
                    Cmd.none
                ]
            , False
            )

        JobTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.jobTable
            in
            ( { model | jobTable = table }, Cmd.map JobTableMsg cmd, False )

        PayTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.payTable
            in
            ( { model | payTable = table }, Cmd.map PayTableMsg cmd, False )

        Refresh ->
            ( { model | detail = Remote.refresh model.detail }, get ctx (path model.id) Api.Employee.detailDecoder GotDetail, False )

        RetryRecords ->
            plain (loadTab ctx { model | records = Remote.NotAsked })

        RetryReports ->
            plain (loadTab ctx { model | reports = Remote.NotAsked })

        RetryActivity ->
            plain (loadTab ctx { model | trail = Remote.NotAsked })

        RetryTasks ->
            plain (loadTab ctx { model | tasks = Remote.NotAsked })

        ToggleTask task done ->
            let
                body =
                    E.object [ ( "done", E.bool done ) ]

                ( key, writes ) =
                    Api.keyFor ctx.keySeed ("task" ++ String.fromInt task.id) body model.writes
            in
            ( { model | writes = writes, notice = Nothing }
            , Api.send (Ui.lang ctx) "PUT" ("/api/onboarding-tasks/" ++ String.fromInt task.id) key body Api.onboardingTaskDecoder TaskSaved
            , False
            )

        TaskSaved result ->
            let
                writes =
                    Api.settleWrite result model.writes
            in
            case result of
                Ok saved ->
                    ( { model
                        | writes = writes
                        , tasks =
                            Remote.map
                                (List.map
                                    (\task ->
                                        if task.id == saved.id then
                                            { task | done = saved.done, doneAt = saved.doneAt }

                                        else
                                            task
                                    )
                                )
                                model.tasks
                      }
                    , Cmd.none
                    , False
                    )

                Err failure ->
                    ( { model | writes = writes, notice = Just failure.message }, Cmd.none, Ui.expired result )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )

        MenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.menu
            in
            ( { model | menu = menu }, Cmd.map MenuMsg cmd, False )

        Go route ->
            ( model, Nav.pushUrl ctx.key (Route.toPath route), False )

        AskTerminate ->
            let
                ( terminate, cmd ) =
                    Terminate.open (Menu.triggerId model.menu) model.terminate
            in
            ( { model | terminate = terminate }, Cmd.map TerminateMsg cmd, False )

        TerminateMsg inner ->
            let
                ( terminate, cmd, out ) =
                    Terminate.update ctx inner model.terminate

                next =
                    { model | terminate = terminate }
            in
            case out of
                Terminate.Terminated ->
                    ( { next | detail = Remote.refresh model.detail, records = Remote.NotAsked, notice = Just (Ui.pick ctx "Siste arbeidsdag er satt." "The last day is set.") }
                    , Cmd.batch [ Cmd.map TerminateMsg cmd, get ctx (path model.id) Api.Employee.detailDecoder GotDetail ]
                    , False
                    )

                Terminate.Expired ->
                    ( next, Cmd.map TerminateMsg cmd, True )

                Terminate.Stay ->
                    ( next, Cmd.map TerminateMsg cmd, False )

        CancelScheduled kind recordId ->
            let
                ( key, writes ) =
                    Api.keyFor ctx.keySeed ("cancel" ++ kind ++ String.fromInt recordId) (E.object []) model.writes
            in
            ( { model | writes = writes, notice = Nothing }
            , Api.send (Ui.lang ctx) "DELETE" (path model.id ++ "/changes/" ++ String.fromInt recordId ++ "?kind=" ++ kind) key (E.object []) (Json.Decode.succeed ()) Cancelled
            , False
            )

        Cancelled result ->
            let
                writes =
                    Api.settleWrite result model.writes
            in
            case result of
                Ok _ ->
                    let
                        ( next, cmd ) =
                            loadTab ctx { model | writes = writes, records = Remote.NotAsked, notice = Just (Ui.pick ctx "Den planlagte endringen er avbrutt." "The scheduled change is cancelled.") }
                    in
                    ( next, cmd, False )

                Err failure ->
                    ( { model | writes = writes, notice = Just failure.message }, Cmd.none, Ui.expired result )


routeOf : Int -> Tab -> Route.Route
routeOf id tab =
    case tab of
        Overview ->
            Route.Employee id

        JobPay ->
            Route.EmployeeJob id

        Activity ->
            Route.EmployeeActivity id



-- View


view : Context -> Model -> Html Msg
view ctx model =
    Layout.stack [ Layout.gap 6 ]
        (header ctx model
            :: RemoteView.view [ RemoteView.id "employee", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ]
                model.detail
                (\detail -> tabBody ctx model detail)
        )


{-| The title stays outside the remote content, so it exists while loading.
-}
header : Context -> Model -> Html Msg
header ctx model =
    let
        t =
            Ui.t ctx

        tabStrip =
            PageHeader.tabs
                (Tabs.view TabsMsg
                    [ Tabs.ariaLabel (t Copy.navDirectory)
                    , Tabs.tabs [ Tabs.tab Overview (t C.overview), Tabs.tab JobPay (t C.jobAndPay), Tabs.tab Activity (t C.activity) ]
                    , Tabs.settings ctx.settings
                    ]
                    model.tabs
                )
    in
    PageHeader.view
        (case Remote.toMaybe model.detail of
            Just detail ->
                let
                    e =
                        detail.employee
                in
                [ PageHeader.title (e.firstName ++ " " ++ e.lastName)
                , PageHeader.breadcrumbs (chain ctx detail)
                , PageHeader.subtitle (e.title ++ " · " ++ e.departmentName)
                , PageHeader.badges [ Badge.status (Ui.statusTone e.status) (Labels.statusLabel (Ui.lang ctx) e.status) ]
                , PageHeader.meta [ PageHeader.metaItem (t Copy.number) e.number ]
                , PageHeader.actions
                    ((if Api.Employee.canEdit detail then
                        [ Button.view [ Button.primary, Button.icon Icon.edit, Button.id "edit-employee", Button.href (Link.internal (Route.toPath (Route.EmployeeEdit e.id))), Button.settings ctx.settings ] (t C.editPersonal) ]

                      else
                        []
                     )
                        ++ [ actionsMenu ctx model detail ]
                    )
                , tabStrip
                ]

            Nothing ->
                [ PageHeader.title (t Copy.navDirectory)
                , PageHeader.backLink { href = Route.toPath Route.Directory, label = t Copy.navDirectory }
                ]
        )


{-| More actions by permission: change job or pay, history and compare, end employment.
-}
actionsMenu : Context -> Model -> Detail -> Html Msg
actionsMenu ctx model detail =
    let
        e =
            detail.employee

        change =
            if ctx.can "employment.change" then
                [ Menu.item (Ui.pick ctx "Endre stilling eller lønn" "Change job or pay") (Go (Route.EmployeeChange e.id)) |> Menu.withIcon Icon.edit ]

            else
                []

        end =
            if ctx.can "employment.change" && e.status /= "terminated" then
                [ Menu.separator
                , Menu.item (Ui.pick ctx "Avslutt ansettelsen" "End employment") AskTerminate |> Menu.danger
                ]

            else
                []
    in
    Menu.view MenuMsg
        [ Menu.label (Ui.pick ctx "Handlinger" "Actions")
        , Menu.items (change ++ [ Menu.item (Ui.pick ctx "Historikk og sammenligning" "History and compare") (Go (Route.EmployeeHistory e.id)) ] ++ end)
        , Menu.alignEnd
        , Menu.settings ctx.settings
        ]
        model.menu


{-| The terminate dialog.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ Terminate.overlay ctx model.records model.terminate |> Klar.Overlay.map TerminateMsg ]


{-| Directory, then the managers from the top down, then the person.
-}
chain : Context -> Detail -> Html Msg
chain ctx detail =
    Breadcrumbs.viewStatic
        [ Breadcrumbs.ariaLabel (Ui.t ctx C.chainLabel)
        , Breadcrumbs.maxItems 6
        , Breadcrumbs.settings ctx.settings
        , Breadcrumbs.items
            (Breadcrumbs.link { label = Ui.t ctx Copy.navDirectory, href = Route.toPath Route.Directory }
                :: List.map (\link -> Breadcrumbs.link { label = link.name, href = Route.toPath (Route.Employee link.id) }) (List.reverse detail.chain)
                ++ [ Breadcrumbs.text (detail.employee.firstName ++ " " ++ detail.employee.lastName) ]
            )
        ]


tabBody : Context -> Model -> Detail -> List (Html Msg)
tabBody ctx model detail =
    (case model.notice of
        Just message ->
            Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] message

        Nothing ->
            Html.text ""
    )
        :: (case Tabs.active model.tabs of
                Overview ->
                    overview ctx model detail

                JobPay ->
                    jobPay ctx model detail

                Activity ->
                    activity ctx model
           )


list : Context -> List (DescriptionList.Item Msg) -> Html Msg
list ctx items =
    DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ] items


nonEmpty : Maybe String -> Maybe String
nonEmpty =
    Maybe.andThen
        (\v ->
            if String.isEmpty v then
                Nothing

            else
                Just v
        )


money : Context -> Maybe Int -> Maybe String -> String
money ctx minor code =
    Maybe.map2 Tuple.pair minor code
        |> Maybe.andThen (\( m, c ) -> Money.currency c |> Maybe.andThen (\cur -> Money.fromMinor cur m))
        |> Maybe.map (Money.toString (Ui.lang ctx))
        |> Maybe.withDefault "-"



-- Overview


overview : Context -> Model -> Detail -> List (Html Msg)
overview ctx model detail =
    let
        t =
            Ui.t ctx

        e =
            detail.employee

        personalRestricted label =
            Ui.restricted ctx label "personal.viewAll"
    in
    [ Text.caption (t C.todayFacts)
    , Layout.grid [ Layout.minColumn 360, Layout.gap 6 ]
        [ Card.view [ Card.title (t Copy.sectionPersonal) ]
            [ list ctx
                ([ DescriptionList.text (t Copy.email) e.email
                 , DescriptionList.text (t Copy.phone) e.phone
                 ]
                    ++ (if detail.access.personal == "none" then
                            [ personalRestricted (t C.privatePhone) ]

                        else
                            [ DescriptionList.maybe (t C.privatePhone) (nonEmpty detail.privatePhone) ]
                       )
                    ++ (case ( detail.birthDate, detail.address ) of
                            ( Just birth, Just address ) ->
                                [ DescriptionList.text (t Copy.birthDate) birth
                                , DescriptionList.maybe (t Copy.address) (nonEmpty (Just address))
                                , DescriptionList.maybe (t C.nationalId) (nonEmpty detail.nationalId)
                                ]

                            _ ->
                                [ personalRestricted (t Copy.birthDate), personalRestricted (t Copy.address) ]
                       )
                )
            ]
        , Card.view [ Card.title (t Copy.sectionJob) ]
            [ list ctx
                ([ DescriptionList.text (t Copy.jobTitle) e.title
                 , DescriptionList.html (t Copy.departmentName) (Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Department e.departmentId))) e.departmentName)
                 , if e.managerId == 0 then
                    DescriptionList.text (t Copy.manager) "-"

                   else
                    DescriptionList.html (t Copy.manager) (Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Employee e.managerId))) e.managerName)
                 , DescriptionList.text (t Copy.location) e.location
                 , DescriptionList.text (t Copy.employmentType) (Labels.employmentLabel (Ui.lang ctx) e.employmentType)
                 , DescriptionList.text (t Copy.hired) e.hireDate
                 ]
                    ++ (if detail.access.employment == "none" then
                            [ Ui.restricted ctx (Ui.pick ctx "Stillingsprosent" "FTE") "employment.viewAll" ]

                        else
                            [ DescriptionList.maybe (Ui.pick ctx "Stillingsprosent" "FTE") (detail.ftePercent |> Maybe.map (\p -> String.fromInt p ++ " %"))
                            , DescriptionList.maybe (Ui.pick ctx "Prøvetid til" "Probation until") (nonEmpty detail.probationEnd)
                            , DescriptionList.maybe (Ui.pick ctx "Oppsigelsestid" "Notice") (detail.noticeMonths |> Maybe.map (\n -> String.fromInt n ++ Ui.pick ctx " mnd" " months"))
                            ]
                       )
                )
            ]
        , Card.view [ Card.title (t Copy.sectionCompensation) ]
            [ list ctx
                (if detail.access.compensation == "none" then
                    [ Ui.restricted ctx (t Copy.salary) "compensation.viewAll" ]

                 else
                    [ DescriptionList.text (t Copy.salary) (money ctx detail.salaryMinor detail.currency)
                    , DescriptionList.text (t Copy.bonus) (detail.bonusPercent |> Maybe.map (\p -> String.fromInt p ++ " %") |> Maybe.withDefault "-")
                    ]
                )
            ]
        , Card.view [ Card.title (t C.contacts) ]
            [ case detail.contacts of
                Nothing ->
                    list ctx [ Ui.restricted ctx (t C.contacts) "personal.viewTeam" ]

                Just [] ->
                    Text.muted (t C.noContacts)

                Just contacts ->
                    list ctx (List.map (\c -> DescriptionList.text (c.name ++ " (" ++ c.relation ++ ")") c.phone) contacts)
            ]
        ]
    , Text.caption (t C.datedFacts)
    , Layout.grid [ Layout.minColumn 360, Layout.gap 6 ]
        [ scheduledCard ctx model detail
        , reportsCard ctx model
        ]
    , if Api.Employee.seesPersonal detail then
        onboardingCard ctx model

      else
        Html.text ""
    ]


scheduledCard : Context -> Model -> Detail -> Html Msg
scheduledCard ctx model detail =
    let
        t =
            Ui.t ctx
    in
    Card.view [ Card.title (t C.scheduledChanges) ]
        (if not (seesRecords detail) then
            [ list ctx [ Ui.restricted ctx (t C.scheduledChanges) "employment.viewAll" ] ]

         else
            RemoteView.view [ RemoteView.id "scheduled", RemoteView.onRetry RetryRecords, RemoteView.settings ctx.settings ]
                model.records
                (\records ->
                    let
                        jobs =
                            records.job |> Maybe.withDefault [] |> List.filter (\r -> r.state == "scheduled")

                        pays =
                            records.pay |> Maybe.withDefault [] |> List.filter (\r -> r.state == "scheduled")
                    in
                    if List.isEmpty jobs && List.isEmpty pays then
                        [ Text.muted (t C.noScheduled) ]

                    else
                        [ list ctx
                            (List.map (\r -> DescriptionList.text (t C.recordFrom ++ " " ++ r.effectiveFrom) (r.title ++ " · " ++ r.departmentName ++ " (" ++ r.reason ++ ")")) jobs
                                ++ List.map (\r -> DescriptionList.text (t C.recordFrom ++ " " ++ r.effectiveFrom) (money ctx (Just r.salaryMinor) (Just r.currency) ++ " (" ++ r.reason ++ ")")) pays
                            )
                        , if ctx.can "employment.change" then
                            Layout.row [ Layout.gap 2 ]
                                (List.map (\r -> cancelButton ctx "job" r.id r.effectiveFrom) jobs
                                    ++ List.map (\r -> cancelButton ctx "pay" r.id r.effectiveFrom) pays
                                )

                          else
                            Html.text ""
                        ]
                )
        )


cancelButton : Context -> String -> Int -> String -> Html Msg
cancelButton ctx kind id from =
    Button.view
        [ Button.secondary
        , Button.small
        , Button.id ("cancel-scheduled-" ++ kind ++ "-" ++ String.fromInt id)
        , Button.onClick (CancelScheduled kind id)
        , Button.settings ctx.settings
        ]
        (Ui.pick ctx ("Avbryt endringen fra " ++ from) ("Cancel the change from " ++ from))


reportsCard : Context -> Model -> Html Msg
reportsCard ctx model =
    let
        t =
            Ui.t ctx
    in
    Card.view [ Card.title (t C.directReports) ]
        (RemoteView.view [ RemoteView.id "reports", RemoteView.onRetry RetryReports, RemoteView.settings ctx.settings ]
            model.reports
            (\reports ->
                if List.isEmpty reports then
                    [ Text.muted (t C.noReports) ]

                else
                    [ Layout.stack [ Layout.gap 2 ]
                        (List.map
                            (\r ->
                                ListItem.view
                                    [ ListItem.secondary (r.title ++ " · " ++ r.departmentName)
                                    , ListItem.href (Route.toPath (Route.Employee r.id))
                                    , ListItem.avatar r.name
                                    ]
                                    r.name
                            )
                            reports
                            ++ [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath Route.Directory ++ "?managerId=" ++ String.fromInt model.id)) (t C.showInDirectory) ]
                        )
                    ]
            )
        )


onboardingCard : Context -> Model -> Html Msg
onboardingCard ctx model =
    let
        t =
            Ui.t ctx
    in
    Card.view [ Card.title (t Copy.sectionOnboarding) ]
        (RemoteView.view
            [ RemoteView.id "onboarding"
            , RemoteView.onRetry RetryTasks
            , RemoteView.settings ctx.settings
            ]
            model.tasks
            (\tasks ->
                if List.isEmpty tasks then
                    [ Text.muted (t Copy.noOnboarding) ]

                else
                    [ Layout.stack [ Layout.gap 2 ]
                        (Text.caption (t (Copy.onboardingProgress (List.length (List.filter .done tasks)) (List.length tasks)))
                            :: List.map (taskRow ctx) tasks
                        )
                    ]
            )
        )


taskRow : Context -> OnboardingTask -> Html Msg
taskRow ctx task =
    Checkbox.view
        [ Checkbox.id ("task-" ++ String.fromInt task.id)
        , Checkbox.label task.title
        , Checkbox.hint (Ui.t ctx (Copy.dueOn task.dueDate))
        , Checkbox.checked task.done
        , Checkbox.onCheck (ToggleTask task)
        ]



-- Job and pay


jobPay : Context -> Model -> Detail -> List (Html Msg)
jobPay ctx model detail =
    let
        t =
            Ui.t ctx

        state r =
            C.recordState r.state (Ui.lang ctx)
    in
    if not (seesRecords detail) then
        [ Card.view [ Card.title (t C.jobAndPay) ] [ list ctx [ Ui.restricted ctx (t C.jobHistory) "employment.viewAll" ] ] ]

    else
        [ Card.view [ Card.title (t C.jobHistory) ]
            [ case Remote.map .job model.records of
                Remote.Loaded Nothing ->
                    list ctx [ Ui.restricted ctx (t C.jobHistory) "employment.viewAll" ]

                remote ->
                    Table.view JobTableMsg
                        [ Table.rowId Ids.int .id
                        , Table.rowLabel .effectiveFrom
                        , Table.remote (Remote.map (Maybe.withDefault []) remote)
                        , Table.columns
                            [ Table.text (Table.columnId "from") (t C.recordFrom) .effectiveFrom [ Table.width 120 ]
                            , Table.text (Table.columnId "title") (t Copy.jobTitle) .title []
                            , Table.text (Table.columnId "department") (t Copy.departmentName) .departmentName []
                            , Table.text (Table.columnId "manager") (t Copy.manager) .managerName []
                            , Table.text (Table.columnId "reason") (t C.recordReason) .reason []
                            , Table.text (Table.columnId "state") (t Copy.status) state []
                            ]
                        , Table.settings ctx.settings
                        , Table.onRetry RetryRecords
                        , Table.ariaLabel (t C.jobHistory)
                        , Table.emptyState [ EmptyState.title (t Copy.noHistory) ]
                        ]
                        model.jobTable
            ]
        , Card.view [ Card.title (t C.payHistory) ]
            [ case Remote.map .pay model.records of
                Remote.Loaded Nothing ->
                    list ctx [ Ui.restricted ctx (t Copy.salary) "compensation.viewAll" ]

                remote ->
                    Table.view PayTableMsg
                        [ Table.rowId Ids.int .id
                        , Table.rowLabel .effectiveFrom
                        , Table.remote (Remote.map (Maybe.withDefault []) remote)
                        , Table.columns
                            [ Table.text (Table.columnId "from") (t C.recordFrom) .effectiveFrom [ Table.width 120 ]
                            , Table.text (Table.columnId "salary") (t Copy.salary) (\r -> money ctx (Just r.salaryMinor) (Just r.currency)) []
                            , Table.text (Table.columnId "bonus") (t Copy.bonus) (\r -> String.fromInt r.bonusPercent ++ " %") []
                            , Table.text (Table.columnId "reason") (t C.recordReason) .reason []
                            , Table.text (Table.columnId "state") (t Copy.status) state []
                            ]
                        , Table.settings ctx.settings
                        , Table.onRetry RetryRecords
                        , Table.ariaLabel (t C.payHistory)
                        , Table.emptyState [ EmptyState.title (t Copy.noHistory) ]
                        ]
                        model.payTable
            ]
        ]



-- Activity


activity : Context -> Model -> List (Html Msg)
activity ctx model =
    let
        t =
            Ui.t ctx
    in
    if not (seesActivity ctx model) then
        [ Card.view [ Card.title (t C.trail) ] [ list ctx [ Ui.restricted ctx (t C.trail) "audit.view" ] ] ]

    else
        [ Card.view [ Card.title (t C.trail) ]
            [ AuditLog.view [ AuditLog.id "employee-trail", AuditLog.onRetry RetryActivity, AuditLog.settings ctx.settings ]
                { label = t C.trail
                , ids = Ids.int
                , entries =
                    Remote.map
                        (\page ->
                            List.indexedMap
                                (\i entry -> AuditLog.entry { id = i, actor = entry.actor, action = entry.summary, at = entry.at })
                                page.items
                        )
                        model.trail
                }
            ]
        , Card.view [ Card.title (t C.whoHasSeen) ]
            (Text.muted (t C.whoHasSeenHint)
                :: RemoteView.view [ RemoteView.id "who-has-seen", RemoteView.onRetry RetryActivity, RemoteView.settings ctx.settings ]
                    model.seen
                    (\seen ->
                        if List.isEmpty seen then
                            [ Text.muted (t C.noViews) ]

                        else
                            [ list ctx (List.map (\v -> DescriptionList.text v.day (v.viewer ++ " · " ++ C.groupName v.group (Ui.lang ctx))) seen) ]
                    )
            )
        ]
