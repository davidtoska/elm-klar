module View exposing (view)

{-| The document of the app: the sign-in form, the print documents without a shell, and the
shell with the page of the address.
-}

import AdminScreens
import Api exposing (User)
import Browser
import Context exposing (Context)
import Copy
import Copy.Palette as PaletteWords
import CustomerPages
import DriverPages
import DriverScreens
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Klar.Spinner as Spinner
import Klar.Theme as Theme
import Live
import Navigation
import Notices
import Page.Dashboard as PageDashboard
import Page.Exceptions as PageExceptions
import Page.Import as PageImport
import Page.Maintenance as PageMaintenance
import Page.NoAccess as PageNoAccess
import Page.NotFound as PageNotFound
import Page.Order as PageOrder
import Page.OrderForm as PageOrderForm
import Page.Orders as PageOrders
import Page.Orders.Bulk as OrdersBulk
import Page.Print.DeliveryNote as PageDeliveryNote
import Page.Search as PageSearch
import Page.Settings as PageSettings
import Page.SignIn as PageSignIn
import Palette
import ReportScreens
import Route
import RoutePages
import Types exposing (Model, Msg(..), context, navigation, paletteEnv)
import VehicleScreens
import WorkOrderScreens


view : Model -> Browser.Document Msg
view model =
    { title = pageName model ++ " · Fleet"
    , body =
        case ( model.session, model.route, model.order ) of
            ( Remote.Loaded user, Route.DeliveryNote _, Just page ) ->
                document model
                    user
                    "order.read"
                    (\ctx -> PageDeliveryNote.view ctx { detail = PageOrder.loaded page, onPrint = PrintNote, onRetry = Reload })

            ( Remote.Loaded user, Route.PlanSheets _ _, _ ) ->
                -- the run sheets of a whole depot are not the driver's own route
                document model
                    user
                    (if user.role == "driver" then
                        "route.plan"

                     else
                        "route.read"
                    )
                    (\ctx -> RoutePages.print ctx model.route { onPrint = PrintNote, onRetry = Reload } model.routes)

            ( Remote.Loaded user, Route.RunSheet _, _ ) ->
                document model user "route.read" (\ctx -> RoutePages.print ctx model.route { onPrint = PrintNote, onRetry = Reload } model.routes)

            ( Remote.Loaded user, _, _ ) ->
                [ Klar.stylesheetFor model.settings, appFrame model user ]

            _ ->
                if model.checking then
                    -- The first session check: neither the form nor the app yet, so a person
                    -- who is signed in never sees the form flash (and a test never types into it).
                    [ Klar.stylesheetFor model.settings, Spinner.panel [ Spinner.size Theme.Large ] (Copy.checkingSession (Settings.locale model.settings)) ]

                else
                    [ Klar.stylesheetFor model.settings, signInView model ]
    }


{-| A print document: no shell, light mode whatever the person's mode (COMMON 1.19). A role that may not
read it gets the reason.
-}
document : Model -> User -> String -> (Context -> Html Msg) -> List (Html Msg)
document model user permission content =
    let
        light =
            Settings.withMode Theme.Light model.settings

        ctx =
            Context.make light model.now (Just user)
    in
    [ Klar.stylesheetFor light
    , Html.div [ Attr.class "print-document" ]
        [ Layout.container [ Layout.maxWidth 960, Layout.padding 4 ]
            [ if List.member permission user.permissions then
                content ctx

              else
                PageNoAccess.view ctx (pageName model)
            ]
        ]
    ]


signInView : Model -> Html Msg
signInView model =
    PageSignIn.view
        { context = context model
        , model = model.signIn
        , failure = model.signInFailure
        , busy = Remote.isLoading model.session
        , demoUsers = model.demoUsers
        , toMsg = SignInMsg
        }


pageName : Model -> String
pageName model =
    Route.title (Settings.locale model.settings) model.route


appFrame : Model -> User -> Html Msg
appFrame model user =
    let
        ctx =
            context model

        env =
            paletteEnv model user

        menu =
            Navigation.userMenu ctx { toMsg = UserMenuMsg, onSwitch = SwitchDemo, state = model.userMenu, users = Remote.toMaybe model.demoUsers, user = user }
    in
    AppShell.view
        ([ AppShell.state ShellMsg model.shell
         , AppShell.settings model.settings
         , AppShell.userName user.name
         , AppShell.userRole (Copy.role ctx.locale user.role)
         , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation ctx model.session model.exceptionCount), SideNav.settings model.settings ] model.shell)
         , AppShell.pageTitle (pageName model)
         , AppShell.overlays (orderOverlays model ctx ++ [ LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard, Overlay.map NoticesMsg (Notices.overlay ctx model.notices) ] ++ List.map (Overlay.map PaletteMsg) (Palette.overlays env model.palette))
         ]
            ++ Palette.shellAttributes env PaletteMsg model.palette
            ++ Navigation.chrome ctx { onLocale = SetLocale, onSignOut = RequestSignOut, live = Layout.row [ Layout.gap 2, Layout.alignCenter ] [ Notices.bell ctx NoticesMsg model.notices, Live.mark ctx LiveMsg model.live ], stale = Live.staleNotice ctx model.live, refusal = model.refusal, onRefusalRead = RefusalRead }
            ++ menu
        )
        -- Keyed by the page's address: a page never reuses the DOM of another, so an event of the
        -- page that was left (a blur of a form field) cannot reach the page that replaced it.
        [ Keyed.node "div"
            []
            [ ( if Route.key model.route == "search" then
                    -- the text changes the address while the person types: the page stays
                    "/search"

                else
                    Route.toPath model.route
              , narrowNotice ctx model user (pageView model user)
              )
            ]
        ]


{-| The planning screens are made for a wide window: below 1024 px a notice says so above the page. Someone
who may not open the page is told only that.
-}
narrowNotice : Context -> Model -> User -> Html Msg -> Html Msg
narrowNotice ctx model user page =
    let
        wide =
            case model.route of
                Route.Plan _ _ ->
                    mayReadDepot user

                Route.Dispatch _ _ ->
                    mayReadDepot user

                Route.RouteSequence _ ->
                    List.member "route.read" user.permissions

                Route.Schedule ->
                    List.member "driver.read" user.permissions

                _ ->
                    False
    in
    if wide && model.width < 1024 then
        Layout.stack [ Layout.gap 4 ]
            [ Alert.view [ Alert.tone Theme.Info, Alert.id "narrow-notice", Alert.title (PaletteWords.word ctx.locale "narrowTitle"), Alert.settings ctx.settings ] (PaletteWords.word ctx.locale "narrowBody")
            , page
            ]

    else
        page


{-| A day and its board show the whole depot: a driver has the own route only.
-}
mayReadDepot : User -> Bool
mayReadDepot user =
    user.role /= "driver" && List.member "route.read" user.permissions


orderOverlays : Model -> Context -> List (Overlay.Overlay Msg)
orderOverlays model ctx =
    case ( model.route, model.order ) of
        ( Route.OrderShow _, Just page ) ->
            List.map (Overlay.map OrderMsg) (PageOrder.overlays ctx page)

        ( Route.WorkOrderShow _, _ ) ->
            List.map (Overlay.map WorkOrdersMsg) (WorkOrderScreens.overlays ctx model.route model.workOrders)

        ( Route.MyStop _, _ ) ->
            List.map (Overlay.map DriverMsg) (DriverPages.overlays ctx model.route model.driver)

        _ ->
            if Route.isImport model.route then
                List.map (Overlay.map ImportMsg) (PageImport.overlays ctx model.imports)

            else if model.route == Route.Orders then
                List.map (Overlay.map OrdersBulkMsg) (OrdersBulk.overlays ctx model.ordersBulk)

            else if Route.key model.route == "customers" then
                List.map (Overlay.map CustomersMsg) (CustomerPages.overlays ctx model.route model.customers)

            else if List.member model.route [ Route.Audit, Route.AdminUsers ] then
                List.map (Overlay.map AdminMsg) (AdminScreens.overlays ctx model.route model.admin)

            else if List.member (Route.key model.route) [ "drivers", "schedule" ] then
                List.map (Overlay.map DriversMsg) (DriverScreens.overlays ctx model.route model.drivers)

            else if Route.key model.route == "vehicles" then
                List.map (Overlay.map VehiclesMsg) (VehicleScreens.overlays ctx model.route model.vehicles)

            else if Route.key model.route == "exceptions" then
                List.map (Overlay.map ExceptionsMsg) (PageExceptions.overlays ctx model.exceptions)

            else
                List.map (Overlay.map RoutesMsg) (RoutePages.overlays ctx model.route model.routes)


pageView : Model -> User -> Html Msg
pageView model user =
    let
        staff =
            user.role /= "driver"

        only allowed body =
            if allowed then
                body

            else
                PageNoAccess.view ctx (pageName model)

        ctx =
            context model

        formPage =
            only (List.member "order.write" user.permissions)
                (case model.orderForm of
                    Just page ->
                        PageOrderForm.view ctx page |> Html.map OrderFormMsg

                    Nothing ->
                        PageNotFound.view ctx
                )

        driverPage =
            only (List.member "route.execute" user.permissions) (DriverPages.view ctx model.route model.driver |> Html.map DriverMsg)

        exceptionPage =
            only (staff && List.member "exception.read" user.permissions)
                (PageExceptions.view
                    { context = ctx, canResolve = List.member "exception.resolve" user.permissions, canNote = List.member "note.write" user.permissions, canExport = List.member "export.csv" user.permissions }
                    model.exceptions
                    |> Html.map ExceptionsMsg
                )

        customerPage =
            only (List.member "customer.read" user.permissions) (CustomerPages.view ctx user.permissions model.route model.customers |> Html.map CustomersMsg)

        driverScreen =
            only (List.member "driver.read" user.permissions) (DriverScreens.view ctx user.permissions model.route model.drivers |> Html.map DriversMsg)

        vehicleScreen =
            only (List.member "vehicle.read" user.permissions) (VehicleScreens.view ctx user.permissions model.route model.vehicles |> Html.map VehiclesMsg)

        workOrderScreen =
            only (List.member "maintenance.read" user.permissions) (WorkOrderScreens.view ctx user.permissions model.route model.workOrders |> Html.map WorkOrdersMsg)

        maintenancePage =
            only (List.member "maintenance.read" user.permissions) (PageMaintenance.view ctx (List.member "maintenance.write" user.permissions) model.maintenance |> Html.map MaintenanceMsg)

        reportPage =
            only (List.member "report.read" user.permissions) (ReportScreens.view ctx model.route model.reports |> Html.map ReportsMsg)

        adminPage permission =
            only (List.member permission user.permissions) (AdminScreens.view ctx user.id model.route model.admin |> Html.map AdminMsg)

        routePage =
            only (List.member "route.read" user.permissions) routeScreen

        depotPage =
            only (mayReadDepot user) routeScreen

        routeScreen =
            RoutePages.view ctx user.permissions model.route model.routes |> Html.map RoutesMsg
    in
    case model.route of
        Route.Dashboard ->
            only (List.member "report.read" user.permissions) (PageDashboard.view { context = ctx, userName = user.name } model.dashboard |> Html.map DashboardMsg)

        Route.Maintenance ->
            maintenancePage

        Route.ReportOnTime ->
            reportPage

        Route.ReportFailures ->
            reportPage

        Route.ReportUtilisation ->
            reportPage

        Route.WorkOrderShow _ ->
            workOrderScreen

        Route.WorkOrderNew ->
            only (List.member "maintenance.write" user.permissions) workOrderScreen

        Route.WorkOrderEdit _ ->
            only (List.member "maintenance.write" user.permissions) workOrderScreen

        Route.Orders ->
            only (staff && List.member "order.read" user.permissions)
                (PageOrders.view
                    { context = ctx
                    , page = model.orders
                    , toMsg = OrdersMsg
                    , canWrite = List.member "order.write" user.permissions
                    , canImport = List.member "order.import" user.permissions
                    , canCancel = List.member "order.cancel" user.permissions
                    , bulk = model.ordersBulk
                    , toBulk = OrdersBulkMsg
                    }
                )

        Route.OrderNew ->
            formPage

        Route.OrderEdit _ ->
            formPage

        Route.OrderDuplicate _ ->
            formPage

        Route.OrderShow _ ->
            case model.order of
                Just page ->
                    only (List.member "order.read" user.permissions) (PageOrder.view ctx user.permissions page |> Html.map OrderMsg)

                Nothing ->
                    PageNotFound.view ctx

        Route.Routes ->
            routePage

        Route.RouteShow _ ->
            routePage

        Route.RouteSequence _ ->
            routePage

        Route.Plan _ _ ->
            depotPage

        Route.Dispatch _ _ ->
            depotPage

        Route.Exceptions ->
            exceptionPage

        Route.ExceptionShow _ ->
            exceptionPage

        Route.Customers ->
            customerPage

        Route.CustomerShow _ ->
            customerPage

        Route.CustomerNew ->
            only (List.member "customer.write" user.permissions) customerPage

        Route.CustomerEdit _ ->
            only (List.member "customer.write" user.permissions) customerPage

        Route.Drivers ->
            driverScreen

        Route.DriverShow _ ->
            driverScreen

        Route.DriverNew ->
            only (List.member "driver.write" user.permissions) driverScreen

        Route.DriverEdit _ ->
            only (List.member "driver.write" user.permissions) driverScreen

        Route.Schedule ->
            driverScreen

        Route.Vehicles ->
            vehicleScreen

        Route.VehicleShow _ ->
            vehicleScreen

        Route.VehicleNew ->
            only (List.member "vehicle.write" user.permissions) vehicleScreen

        Route.VehicleEdit _ ->
            only (List.member "vehicle.write" user.permissions) vehicleScreen

        Route.MyRoute ->
            driverPage

        Route.MyStop _ ->
            driverPage

        Route.MyCheck ->
            driverPage

        Route.MyCloseOut ->
            driverPage

        Route.RouteCloseOut _ ->
            driverPage

        Route.RouteCheck _ ->
            driverPage

        Route.OrderImport _ ->
            only (List.member "order.import" user.permissions) (PageImport.view ctx model.imports |> Html.map ImportMsg)

        Route.Audit ->
            adminPage "audit.read"

        Route.AdminUsers ->
            adminPage "user.admin"

        Route.AdminRoles ->
            adminPage "user.admin"

        Route.AdminRules ->
            adminPage "user.admin"

        Route.Search _ ->
            PageSearch.view ctx model.search |> Html.map SearchMsg

        Route.Settings ->
            PageSettings.view { context = ctx, user = user, depots = model.depots, toMsg = SettingsMsg, setLocale = SetLocale, setMode = SetMode, setDensity = SetDensity } model.ownSettings

        _ ->
            -- the print documents have no shell, and an unknown address is not found
            PageNotFound.view ctx
