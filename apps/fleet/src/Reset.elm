module Reset exposing (adminStep, customersStep, driversStep, enterScreens, expireFailure, expireOnMaybe, forgetLists, importStep, landList, reportsUpdate, searchUpdate, settingsUpdate, vehiclesStep, workOrdersStep, workOrdersUpdate)

{-| What Main does when the server ends a session or the person changes: nothing the last user
loaded stays.
-}

import AdminScreens
import Api exposing (User)
import Browser.Navigation as Nav
import CustomerPages
import DriverPages
import DriverScreens
import Kinds
import Klar.Api as KlarApi
import Klar.LeaveGuard as LeaveGuard
import Klar.Remote as Remote
import Lists
import Live
import Notices
import Page.Dashboard as PageDashboard
import Page.Exceptions as PageExceptions
import Page.Import as PageImport
import Page.Maintenance as Maintenance
import Page.Orders.Bulk as OrdersBulk
import Page.Search as PageSearch
import Page.Settings as PageSettings
import Palette
import Preferences
import ReportScreens
import Route
import RoutePages
import Time
import Types exposing (Model, Msg(..), adminEnv, customersEnv, driversEnv, vehiclesEnv, workOrdersEnv)
import VehicleScreens
import WorkOrderScreens


expireOnMaybe : Maybe Remote.Problem -> Model -> Model
expireOnMaybe failure model =
    Maybe.map (\f -> expireFailure f model) failure |> Maybe.withDefault model


{-| The session has ended. Another answer that says the same, after that, changes nothing: the person may be
signing in again.
-}
expireFailure : Remote.Problem -> Model -> Model
expireFailure failure model =
    if KlarApi.sessionEnded failure && Remote.toMaybe model.session /= Nothing then
        { model | session = Remote.Failed failure, signInFailure = Just failure }

    else
        model


{-| Sign-out and the demo switch start from empty lists. What was asked for before is not heard after it
(`person`), and the new pages take keys of their own (`visits`).
-}
forgetLists : Model -> Model
forgetLists before =
    let
        model =
            { before | person = before.person + 1, visits = before.visits + 1 }

        seed name =
            Types.seedOf model ++ "-" ++ name
    in
    { model
        | dashboard = PageDashboard.init
        , orders = Lists.init (Kinds.orders Time.utc model.now)
        , ordersBulk = OrdersBulk.init (seed "bulk")
        , vehicles = VehicleScreens.init
        , maintenance = Maintenance.init
        , workOrders = WorkOrderScreens.init
        , reports = ReportScreens.init
        , admin = AdminScreens.init
        , imports = PageImport.init ""
        , ownSettings = PageSettings.init (seed "settings")
        , preferenceSave = Preferences.idle
        , depots = Remote.NotAsked
        , customers = CustomerPages.init
        , drivers = DriverScreens.init
        , routes = RoutePages.init
        , exceptions = PageExceptions.init (seed "exceptions")
        , exceptionCount = Nothing
        , driver = DriverPages.init
        , order = Nothing
        , orderForm = Nothing
        , flash = Nothing
        , refusal = Nothing
        , live = Live.init
        , notices = Notices.init model.notices.keys
        , palette = Palette.init
        , guard = LeaveGuard.setDirty () False model.guard
        , search = PageSearch.init
    }


{-| What a list asks of Main: remember the query, write the address, end a session that the
server ended.
-}
landList : Lists.Out -> Model -> Cmd Msg -> ( Model, Cmd Msg )
landList out model cmd =
    ( { model | query = out.query } |> expireOnMaybe out.expired
    , Cmd.batch [ cmd, Maybe.map (Nav.replaceUrl model.key) out.address |> Maybe.withDefault Cmd.none ]
    )


{-| The leave guard follows the forms and drawers of the page that is open. A late answer to a page that is
left reaches its model still, and says nothing about the page the person is on: `keys` are the menu items
of the screens the step belongs to.
-}
guard : List String -> Bool -> Model -> Model
guard keys dirty model =
    if List.member (Route.key model.route) keys then
        { model | guard = LeaveGuard.setDirty () dirty model.guard }

    else
        model


{-| A step of the customer screens: the list's own request, the leave guard follows the form, an address
after a save, and a 401 ends the session.
-}
customersStep : Model -> CustomerPages.Step -> ( Model, Cmd Msg )
customersStep model step =
    let
        ( landed, cmd ) =
            landList step.out { model | customers = step.model } (Cmd.map CustomersMsg step.cmd)

        guarded =
            guard [ "customers" ] (CustomerPages.dirty model.route step.model) landed
    in
    ( expireOnMaybe step.expired guarded
    , Cmd.batch [ cmd, Maybe.map (Nav.pushUrl model.key) step.go |> Maybe.withDefault Cmd.none ]
    )


{-| A step of the driver screens, as `customersStep`.
-}
driversStep : Model -> DriverScreens.Step -> ( Model, Cmd Msg )
driversStep model step =
    let
        ( landed, cmd ) =
            landList step.out { model | drivers = step.model } (Cmd.map DriversMsg step.cmd)

        guarded =
            guard [ "drivers", "schedule" ] (DriverScreens.dirty model.route step.model) landed
    in
    ( expireOnMaybe step.expired guarded
    , Cmd.batch [ cmd, Maybe.map (Nav.pushUrl model.key) step.go |> Maybe.withDefault Cmd.none ]
    )


{-| The maintenance screen opens fresh at every visit.
-}
maintenanceStep : Model -> ( Maintenance.Model, Cmd Maintenance.Msg ) -> ( Model, Cmd Msg )
maintenanceStep model ( page, cmd ) =
    ( { model | maintenance = page }, Cmd.map MaintenanceMsg cmd )


{-| A step of the vehicle screens, as `customersStep`.
-}
vehiclesStep : Model -> VehicleScreens.Step -> ( Model, Cmd Msg )
vehiclesStep model step =
    let
        ( landed, cmd ) =
            landList step.out { model | vehicles = step.model } (Cmd.map VehiclesMsg step.cmd)

        guarded =
            guard [ "vehicles" ] (VehicleScreens.dirty model.route step.model) landed
    in
    ( expireOnMaybe step.expired guarded
    , Cmd.batch [ cmd, Maybe.map (Nav.pushUrl model.key) step.go |> Maybe.withDefault Cmd.none ]
    )


{-| A step of the work order screens: the guard follows the form, a saved order opens.
-}
workOrdersStep : Model -> WorkOrderScreens.Step -> ( Model, Cmd Msg )
workOrdersStep model step =
    let
        guarded =
            guard [ "work-orders" ] (WorkOrderScreens.dirty model.route step.model) { model | workOrders = step.model }
    in
    ( expireOnMaybe step.expired guarded
    , Cmd.batch [ Cmd.map WorkOrdersMsg step.cmd, Maybe.map (Nav.pushUrl model.key) step.go |> Maybe.withDefault Cmd.none ]
    )


workOrdersUpdate : WorkOrderScreens.Msg -> Model -> ( Model, Cmd Msg )
workOrdersUpdate inner model =
    workOrdersStep model (WorkOrderScreens.update (workOrdersEnv model) (Types.context model) inner model.workOrders)


{-| A step of the report screens: a changed control writes the new address, a 401 ends the session.
-}
reportsUpdate : ReportScreens.Msg -> Model -> ( Model, Cmd Msg )
reportsUpdate inner model =
    reportsStep model (ReportScreens.update inner model.reports)


reportsStep : Model -> ReportScreens.Step -> ( Model, Cmd Msg )
reportsStep model step =
    ( expireOnMaybe step.expired { model | reports = step.model }
    , Cmd.batch [ Cmd.map ReportsMsg step.cmd, Maybe.map (Nav.pushUrl model.key) step.go |> Maybe.withDefault Cmd.none ]
    )


{-| A step of the settings page: its own password form.
-}
settingsUpdate : PageSettings.Msg -> Model -> ( Model, Cmd Msg )
settingsUpdate inner model =
    PageSettings.update (Types.context model) inner model.ownSettings
        |> Tuple.mapBoth (\page -> expireOnMaybe (PageSettings.failure inner) { model | ownSettings = page }) (Cmd.map SettingsMsg)


{-| A step of the search page: a settled text goes to the address.
-}
searchUpdate : PageSearch.Msg -> Model -> ( Model, Cmd Msg )
searchUpdate inner model =
    let
        ( page, cmd, address ) =
            PageSearch.update inner model.search
    in
    ( expireOnMaybe (PageSearch.failure inner) { model | search = page }
    , Cmd.batch [ Cmd.map SearchMsg cmd, Maybe.map (Nav.replaceUrl model.key) address |> Maybe.withDefault Cmd.none ]
    )


{-| A step of the import: unsaved corrections ask before leaving, an uploaded file opens its batch.
-}
importStep : Model -> PageImport.Step -> ( Model, Cmd Msg )
importStep model step =
    ( expireOnMaybe step.expired { model | imports = step.model, guard = LeaveGuard.setDirty () (step.dirty && Route.isImport model.route) model.guard }
    , Cmd.batch [ Cmd.map ImportMsg step.cmd, Maybe.map (Nav.pushUrl model.key) step.go |> Maybe.withDefault Cmd.none ]
    )


{-| A step of the audit log and the administration screens.
-}
adminStep : Model -> AdminScreens.Step -> ( Model, Cmd Msg )
adminStep model step =
    landList step.out { model | admin = step.model } (Cmd.map AdminMsg step.cmd)
        |> Tuple.mapFirst (guard [ Route.key Route.AdminUsers ] (AdminScreens.dirty model.route step.model) >> expireOnMaybe step.expired)


{-| Opening the customer, driver and vehicle addresses, for a person who may read them.
-}
enterScreens : User -> Model -> Maybe ( Model, Cmd Msg )
enterScreens user model =
    if Route.key model.route == "search" then
        case model.route of
            Route.Search text ->
                Just (PageSearch.enter text model.search |> Tuple.mapBoth (\page -> { model | search = page }) (Cmd.map SearchMsg))

            _ ->
                Nothing

    else if model.route == Route.Settings then
        Just ( { model | depots = Remote.refresh model.depots }, Api.get "/api/depots" Api.depotsDecoder GotDepots )

    else if Route.isImport model.route && List.member "order.import" user.permissions then
        Just (importStep model (PageImport.enter (Types.context model) (Types.seedOf model ++ "-import") (Route.importId model.route) model.imports))

    else if Route.key model.route == "customers" && List.member "customer.read" user.permissions then
        Just (customersStep model (CustomerPages.enter (customersEnv model) model.route model.customers))

    else if List.member (Route.key model.route) [ "drivers", "schedule" ] && List.member "driver.read" user.permissions then
        Just (driversStep model (DriverScreens.enter (driversEnv model) model.route model.drivers))

    else if Route.key model.route == "maintenance" && List.member "maintenance.read" user.permissions then
        Just (maintenanceStep model Maintenance.open)

    else if List.member (Route.key model.route) [ "reports-on-time", "reports-failures", "reports-utilisation" ] && List.member "report.read" user.permissions then
        Just (reportsStep model (ReportScreens.enter (Types.context model) model.query model.route model.reports))

    else if Route.key model.route == "work-orders" && List.member "maintenance.read" user.permissions then
        Just (workOrdersStep model (WorkOrderScreens.enter (workOrdersEnv model) model.route model.workOrders))

    else if Route.key model.route == "vehicles" && List.member "vehicle.read" user.permissions then
        Just (vehiclesStep model (VehicleScreens.enter (vehiclesEnv model) model.route model.vehicles))

    else if (model.route == Route.Audit && List.member "audit.read" user.permissions) || (List.member model.route [ Route.AdminUsers, Route.AdminRoles, Route.AdminRules ] && List.member "user.admin" user.permissions) then
        Just (adminStep model (AdminScreens.enter (adminEnv model) model.route model.admin))

    else
        Nothing
