module Page.Employee exposing (Model, Msg, Tab(..), init, overlays, showTab, subscriptions, update, view)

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

import Api exposing (Page)
import Api.Checklist
import Api.Employee exposing (Detail, Records, Report, TrailEntry, Viewing)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Copy.Employee as C
import Copy.Labels as Labels
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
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
import Page.EmployeeActions as Actions
import Page.EmployeeActivity as ActivityView
import Page.EmployeeDocuments as DocumentsTab
import Page.EmployeeJob as JobTab
import Page.EmployeeLeave as TimeOff
import Page.EmployeeReviews as ReviewsTab
import Page.EmployeeScheduled as Scheduled
import Page.EmployeeTerminate as Terminate
import Page.PendingChanges as PendingChanges
import Route
import Ui


type Tab
    = Overview
    | JobPay
    | Activity
    | TimeOff
    | Reviews
    | Documents


type alias Model =
    { id : Int
    , tabs : Tabs.State Tab
    , detail : Remote Detail
    , records : Remote Records
    , reports : Remote (List Report)
    , trail : Remote (Page TrailEntry)
    , seen : Remote (List Viewing)
    , tasks : Remote (Page Api.Checklist.RunRow)
    , leave : TimeOff.Model
    , reviews : ReviewsTab.Model
    , documents : DocumentsTab.Model
    , jobTable : Table.State Int
    , payTable : Table.State Int
    , scheduled : Scheduled.Model
    , notice : Maybe String
    , menu : Menu.State
    , terminate : Terminate.Model
    , pending : PendingChanges.Model
    }


type Msg
    = GotDetail (Result Remote.Problem Detail)
    | GotRecords (Result Remote.Problem Records)
    | GotReports (Result Remote.Problem (List Report))
    | GotTrail (Result Remote.Problem (Page TrailEntry))
    | GotSeen (Result Remote.Problem (List Viewing))
    | GotTasks (Result Remote.Problem (Page Api.Checklist.RunRow))
    | LeaveMsg TimeOff.Msg
    | ReviewsMsg ReviewsTab.Msg
    | DocumentsMsg DocumentsTab.Msg
    | TabsMsg (Tabs.Msg Tab)
    | JobTableMsg Table.Msg
    | PayTableMsg Table.Msg
    | Refresh
    | RetryRecords
    | RetryReports
    | RetryActivity
    | RetryTasks
    | DismissNotice
    | NoOp
    | MenuMsg Menu.Msg
    | Go Route.Route
    | AskTerminate
    | TerminateMsg Terminate.Msg
    | ScheduledMsg Scheduled.Msg
    | PendingMsg PendingChanges.Msg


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
            , leave = TimeOff.init
            , reviews = ReviewsTab.init ctx id
            , documents = DocumentsTab.init ctx
            , jobTable = Table.init "job-records"
            , payTable = Table.init "pay-records"
            , scheduled = Scheduled.init ctx
            , notice = Nothing
            , menu = Menu.init ("employee-actions-" ++ String.fromInt id)
            , terminate = Terminate.init ctx id
            , pending = PendingChanges.init ctx
            }
    in
    ( model, Cmd.batch [ get ctx (path id) Api.Employee.detailDecoder GotDetail, Cmd.map PendingMsg (PendingChanges.load ctx id) ] )


{-| The router opened another tab of the same employee: keep what is loaded.
-}
showTab : Context -> Tab -> Model -> ( Model, Cmd Msg )
showTab ctx tab model =
    let
        ( next, cmd ) =
            loadTab ctx { model | tabs = Tabs.setActive tab model.tabs }
    in
    ( next, Cmd.batch [ cmd, revealTab next ] )


{-| On a phone the strip is wider than the page: the tab the address names is scrolled into view.
-}
revealTab : Model -> Cmd Msg
revealTab model =
    Cmd.map TabsMsg (Tabs.reveal model.tabs)


path : Int -> String
path id =
    "/api/employees/" ++ String.fromInt id


get : Context -> String -> Decoder a -> (Result Remote.Problem a -> Msg) -> Cmd Msg
get ctx url decoder toMsg =
    Api.get (Ui.lang ctx) url decoder toMsg


seesTasks : Context -> Detail -> Bool
seesTasks ctx detail =
    Api.Employee.seesPersonal detail && ctx.can "checklists.work"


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
                            if seesTasks ctx detail && m2.tasks == Remote.NotAsked then
                                ( { m2 | tasks = Remote.Loading }, get ctx (path model.id ++ "/checklists") Api.Checklist.rowsDecoder GotTasks )

                            else
                                ( m2, Cmd.none )
                    in
                    ( m3, Cmd.batch [ c1, c2, c3 ] )

                JobPay ->
                    ( m1, c1 )

                TimeOff ->
                    whenAllowed detail.can.leave ( m1, c1 ) <| \_ -> TimeOff.load ctx model.id m1.leave |> Tuple.mapBoth (\l -> { m1 | leave = l }) (\c -> Cmd.batch [ c1, Cmd.map LeaveMsg c ])

                Reviews ->
                    whenAllowed detail.can.reviews ( m1, c1 ) <| \_ -> ReviewsTab.load ctx model.id m1.reviews |> Tuple.mapBoth (\r -> { m1 | reviews = r }) (\c -> Cmd.batch [ c1, Cmd.map ReviewsMsg c ])

                Documents ->
                    DocumentsTab.load ctx model.id m1.documents |> Tuple.mapBoth (\d -> { m1 | documents = d }) (\c -> Cmd.batch [ c1, Cmd.map DocumentsMsg c ])

                Activity ->
                    if detail.can.activity && m1.trail == Remote.NotAsked then
                        ( { m1 | trail = Remote.Loading, seen = Remote.Loading }
                        , Cmd.batch
                            [ c1
                            , get ctx (path model.id ++ "/trail?pageSize=100") Api.Employee.trailPageDecoder GotTrail
                            , get ctx (path model.id ++ "/access-log") Api.Employee.accessLogDecoder GotSeen
                            ]
                        )

                    else
                        ( m1, c1 )


{-| A tab the viewer may not read asks for nothing.
-}
whenAllowed : Bool -> a -> (() -> a) -> a
whenAllowed allowed otherwise ask =
    if allowed then
        ask ()

    else
        otherwise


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
                    loadTab ctx { model | detail = Remote.settle model.detail result }
            in
            ( next
            , if Remote.toMaybe model.detail == Nothing then
                -- the strip is drawn with the person, so this is the first time it is there
                Cmd.batch [ cmd, revealTab next ]

              else
                cmd
            , Ui.expired result
            )

        PendingMsg inner ->
            let
                ( pending, cmd, ended ) =
                    PendingChanges.update ctx model.id inner model.pending
            in
            ( { model | pending = pending }, Cmd.map PendingMsg cmd, ended )

        GotRecords result ->
            ( { model | records = Remote.settle model.records result }, Cmd.none, Ui.expired result )

        GotReports result ->
            ( { model | reports = Remote.settle model.reports result }, Cmd.none, Ui.expired result )

        GotTrail result ->
            ( { model | trail = Remote.settle model.trail result }, Cmd.none, Ui.expired result )

        GotSeen result ->
            ( { model | seen = Remote.settle model.seen result }, Cmd.none, Ui.expired result )

        GotTasks result ->
            ( { model | tasks = Remote.settle model.tasks result }, Cmd.none, Ui.expired result )

        LeaveMsg inner ->
            TimeOff.update inner model.leave |> (\( l, ended ) -> loadTab ctx { model | leave = l } |> (\( m, c ) -> ( m, c, ended )))

        ReviewsMsg inner ->
            ReviewsTab.update ctx inner model.reviews |> (\( r, c1, ended ) -> loadTab ctx { model | reviews = r } |> (\( m, c2 ) -> ( m, Cmd.batch [ Cmd.map ReviewsMsg c1, c2 ], ended )))

        DocumentsMsg inner ->
            DocumentsTab.update ctx model.id inner model.documents |> (\( d, c, ended ) -> ( { model | documents = d }, Cmd.map DocumentsMsg c, ended ))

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

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )

        NoOp ->
            plain ( model, Cmd.none )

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
                    ( { next | detail = Remote.refresh model.detail, records = Remote.NotAsked, notice = Just (Ui.t ctx C.lastDaySet) }
                    , Cmd.batch [ Cmd.map TerminateMsg cmd, get ctx (path model.id) Api.Employee.detailDecoder GotDetail ]
                    , False
                    )

                Terminate.Expired ->
                    ( next, Cmd.map TerminateMsg cmd, True )

                Terminate.Stay ->
                    ( next, Cmd.map TerminateMsg cmd, False )

        ScheduledMsg inner ->
            let
                ( scheduled, cmd, out ) =
                    Scheduled.update ctx inner model.scheduled

                next =
                    { model | scheduled = scheduled }
            in
            case out of
                Scheduled.Changed text ->
                    ( { next | detail = Remote.refresh model.detail, records = Remote.NotAsked, notice = Just text }
                    , Cmd.batch [ Cmd.map ScheduledMsg cmd, get ctx (path model.id) Api.Employee.detailDecoder GotDetail, Klar.focus "employee-notice" NoOp ]
                    , False
                    )

                Scheduled.Expired ->
                    ( next, Cmd.map ScheduledMsg cmd, True )

                Scheduled.Stay ->
                    ( next, Cmd.map ScheduledMsg cmd, False )


routeOf : Int -> Tab -> Route.Route
routeOf id tab =
    case tab of
        Overview ->
            Route.Employee id

        JobPay ->
            Route.EmployeeJob id

        Activity ->
            Route.EmployeeActivity id

        TimeOff ->
            Route.EmployeeLeave id

        Reviews ->
            Route.EmployeeReviews id

        Documents ->
            Route.EmployeeDocuments id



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

        tabStrip detail =
            PageHeader.tabs
                (Tabs.view TabsMsg
                    [ Tabs.ariaLabel (t Copy.navDirectory)
                    , Tabs.tabs
                        ([ ( True, Overview, t C.overview )
                         , ( True, JobPay, t C.jobAndPay )
                         , ( detail.can.activity, Activity, t C.activity )
                         , ( detail.can.leave, TimeOff, Ui.pick ctx "Fravær" "Time off" )
                         , ( detail.can.reviews, Reviews, Ui.pick ctx "Vurderinger" "Reviews" )
                         , ( DocumentsTab.shows ctx model.id, Documents, Ui.pick ctx "Dokumenter" "Documents" )
                         ]
                            |> List.filter (\( shown, tab, _ ) -> shown || tab == Tabs.active model.tabs)
                            |> List.map (\( _, tab, label ) -> Tabs.tab tab label)
                        )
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
                , PageHeader.breadcrumbs (Actions.chain ctx detail)
                , PageHeader.subtitle (e.title ++ " · " ++ e.departmentName)
                , PageHeader.badges [ Badge.status (Ui.statusTone e.state) (Labels.statusLabel (Ui.lang ctx) e.state) ]
                , PageHeader.meta [ PageHeader.metaItem (t Copy.number) e.number ]
                , PageHeader.actions
                    ((if Api.Employee.canEdit detail then
                        [ Button.view [ Button.primary, Button.icon Icon.edit, Button.id "edit-employee", Button.href (Link.internal (Route.toPath (Route.EmployeeEdit e.id))), Button.settings ctx.settings ] (t C.editPersonal) ]

                      else
                        []
                     )
                        ++ (if detail.can.confirmPrinted then
                                [ Button.view [ Button.secondary, Button.icon Icon.print, Button.id "print-confirmation-link", Button.href (Link.internal (Route.toPath (Route.PrintConfirmation e.id))), Button.newTab, Button.settings ctx.settings ] (Ui.pick ctx "Skriv ut bekreftelse" "Print confirmation") ]

                            else
                                []
                           )
                        ++ [ Actions.view ctx { toMsg = MenuMsg, go = Go, terminate = AskTerminate, undoTermination = ScheduledMsg (Scheduled.askUndo (Menu.triggerId model.menu) detail.terminationDate) } model.menu detail ]
                    )
                , tabStrip detail
                ]

            Nothing ->
                [ PageHeader.title (t Copy.navDirectory)
                , PageHeader.backLink { href = Route.toPath Route.Directory, label = t Copy.navDirectory }
                ]
        )


{-| The terminate dialog and the question before a scheduled change is cancelled.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    List.map (Klar.Overlay.map TerminateMsg) (Terminate.overlays ctx model.records model.terminate)
        ++ (Scheduled.overlay ctx model.id model.scheduled |> Klar.Overlay.map ScheduledMsg)
        :: List.map (Klar.Overlay.map ReviewsMsg) (ReviewsTab.overlays ctx model.reviews)
        ++ List.map (Klar.Overlay.map DocumentsMsg) (DocumentsTab.overlays ctx model.documents)


{-| The progress of an upload on the Documents tab.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.map DocumentsMsg (DocumentsTab.subscriptions model.documents)


tabBody : Context -> Model -> Detail -> List (Html Msg)
tabBody ctx model detail =
    let
        -- the address of a tab that is not offered
        closed title permission =
            [ Card.view [ Card.title title ] [ list ctx [ Ui.restricted ctx title permission ] ] ]
    in
    (case model.notice of
        Just message ->
            Alert.view [ Alert.tone Theme.Success, Alert.id "employee-notice", Alert.polite, Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] message

        Nothing ->
            Html.text ""
    )
        :: (case Tabs.active model.tabs of
                Overview ->
                    List.map (Html.map PendingMsg) (PendingChanges.view ctx [ "change", "bank" ] model.pending) ++ overview ctx model detail

                JobPay ->
                    List.map (Html.map PendingMsg) (PendingChanges.view ctx [ "change" ] model.pending) ++ jobPay ctx model detail

                Activity ->
                    ActivityView.activity ctx { canSee = detail.can.activity, onRetry = RetryActivity } model.trail model.seen

                TimeOff ->
                    if detail.can.leave then
                        [ Html.map LeaveMsg (TimeOff.view ctx model.id model.leave) ]

                    else
                        closed (Ui.pick ctx "Fravær" "Time off") "leave.viewAll"

                Reviews ->
                    if detail.can.reviews then
                        [ Html.map ReviewsMsg (ReviewsTab.view ctx model.reviews) ]

                    else
                        closed (Ui.pick ctx "Vurderinger" "Reviews") "reviews.manage"

                Documents ->
                    if DocumentsTab.shows ctx model.id then
                        [ Html.map DocumentsMsg (DocumentsTab.view ctx model.documents) ]

                    else
                        closed (Ui.pick ctx "Dokumenter" "Documents") "documents.manage"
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
                                [ DescriptionList.text (t Copy.birthDate) (Ui.day ctx birth)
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
                 , DescriptionList.text (t Copy.hired) (Ui.day ctx e.hireDate)
                 ]
                    ++ (if detail.access.employment == "none" then
                            [ Ui.restricted ctx (Ui.pick ctx "Stillingsprosent" "FTE") "employment.viewAll" ]

                        else
                            [ DescriptionList.maybe (Ui.pick ctx "Stillingsprosent" "FTE") (detail.ftePercent |> Maybe.map (\p -> String.fromInt p ++ " %"))
                            , DescriptionList.maybe (Ui.pick ctx "Prøvetid til" "Probation until") (nonEmpty detail.probationEnd |> Maybe.map (Ui.day ctx))
                            , DescriptionList.maybe (Ui.pick ctx "Oppsigelsestid" "Notice") (detail.noticeMonths |> Maybe.map (\n -> Ui.count ctx n ( "måned", "måneder" ) ( "month", "months" )))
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
                    list ctx (List.map (\c -> DescriptionList.text (Labels.contact c.name (Labels.relation (Ui.lang ctx) c.relation)) c.phone) contacts)
            ]
        ]
    , Text.caption (t C.datedFacts)
    , Layout.grid [ Layout.minColumn 360, Layout.gap 6 ]
        [ if seesRecords detail then
            Scheduled.card ctx { onRetry = RetryRecords, toMsg = ScheduledMsg } detail model.records

          else
            Card.view [ Card.title (t C.scheduledChanges) ] [ list ctx [ Ui.restricted ctx (t C.scheduledChanges) "employment.viewAll" ] ]
        , reportsCard ctx model
        ]
    , if seesTasks ctx detail then
        ActivityView.checklistsCard ctx { onRetry = RetryTasks } model.tasks

      else
        Html.text ""
    ]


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



-- Job and pay


jobPay : Context -> Model -> Detail -> List (Html Msg)
jobPay ctx model detail =
    let
        t =
            Ui.t ctx
    in
    if not (seesRecords detail) then
        [ Card.view [ Card.title (t C.jobAndPay) ] [ list ctx [ Ui.restricted ctx (t C.jobHistory) "employment.viewAll" ] ] ]

    else
        JobTab.view ctx
            { job = JobTableMsg, pay = PayTableMsg, onRetry = RetryRecords, money = money ctx }
            { jobTable = model.jobTable, payTable = model.payTable, records = model.records }
