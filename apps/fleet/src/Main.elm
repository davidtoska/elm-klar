port module Main exposing (main)

import AdminScreens
import Api exposing (Failure, Order, User)
import Browser
import Browser.Dom
import Browser.Events
import Browser.Navigation as Nav
import Copy.OrderForm as FormWords
import CustomerPages
import DriverPages
import DriverScreens
import Json.Decode as D
import Json.Encode as E
import Kinds
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard exposing (Answer(..), Change(..))
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Lists
import Live
import LiveRefresh exposing (loadCount)
import Navigation
import Notices
import Page.Dashboard as PageDashboard
import Page.Exceptions as PageExceptions
import Page.Import as PageImport
import Page.Maintenance as Maintenance
import Page.Order as PageOrder
import Page.OrderForm as PageOrderForm
import Page.Orders.Bulk as OrdersBulk
import Page.Search as PageSearch
import Page.Settings as PageSettings
import Page.SignIn as PageSignIn
import Palette
import Preferences
import ReportScreens
import Reset exposing (adminStep, customersStep, driversStep, enterScreens, expireFailure, expireOnMaybe, forgetLists, importStep, landList, reportsUpdate, searchUpdate, settingsUpdate, vehiclesStep, workOrdersUpdate)
import Route exposing (Route)
import RoutePages
import Task
import Time
import Types exposing (Model, Msg(..), adminEnv, context, customersEnv, driversEnv, navigation, paletteEnv, place, routesEnv, vehiclesEnv)
import Ui.Refused as Refused
import Url exposing (Url)
import VehicleScreens
import View
import WorkOrderScreens


port savePreferences : String -> Cmd msg


port printPage : () -> Cmd msg



-- MODEL


main : Program D.Value Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = View.view
        , subscriptions = subscriptions
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : D.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        route =
            Route.fromUrl url
    in
    ( { key = key
      , route = route
      , shell = AppShell.init { id = "fleet-shell", key = key, url = url }
      , settings = Preferences.fromFlags flags
      , now = Time.millisToPosix 0
      , userMenu = Menu.init "user-menu"
      , session = Remote.Loading
      , checking = True
      , signIn = PageSignIn.init
      , signInFailure = Nothing
      , demoUsers = Remote.Loading
      , dashboard = PageDashboard.init
      , query = Maybe.withDefault "" url.query
      , orders = Lists.init (Kinds.orders Time.utc (Time.millisToPosix 0))
      , ordersBulk = OrdersBulk.init
      , vehicles = VehicleScreens.init
      , maintenance = Maintenance.init
      , workOrders = WorkOrderScreens.init
      , reports = ReportScreens.init
      , admin = AdminScreens.init
      , imports = PageImport.init ""
      , ownSettings = PageSettings.init
      , preferenceSave = Preferences.idle
      , depots = Remote.NotAsked
      , customers = CustomerPages.init
      , drivers = DriverScreens.init
      , routes = RoutePages.init
      , exceptions = PageExceptions.init (D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "page")
      , exceptionCount = Nothing
      , from = Route.NotFound
      , driver = DriverPages.init
      , seed = D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "page"
      , visits = 0
      , order = Nothing
      , orderForm = Nothing
      , guard = LeaveGuard.initAt "leave-dialog" key Route.target url
      , flash = Nothing
      , live = Live.init
      , notices = Notices.init
      , palette = Palette.init
      , search = PageSearch.init
      , lastUser = Nothing
      , width = 1280
      }
    , Cmd.batch
        [ Api.get "/api/session" Api.userDecoder GotSession
        , Api.get "/api/demo-users" Api.demoUsersDecoder GotDemoUsers
        , Task.perform Tick Time.now
        , Task.perform (\seen -> GotWidth (round seen.viewport.width)) Browser.Dom.getViewport
        ]
    )


remember : Model -> ( Model, Cmd Msg )
remember model =
    let
        ( next, cmd ) =
            if Remote.toMaybe model.session == Nothing then
                ( model, Cmd.none )

            else
                sendPreferences (Preferences.ask model.preferenceSave) model
    in
    ( next, Cmd.batch [ savePreferences (E.encode 0 (Settings.encodePreferences model.settings)), cmd ] )


sendPreferences : ( Preferences.Saving, Bool ) -> Model -> ( Model, Cmd Msg )
sendPreferences ( saving, now ) model =
    if now then
        ( { model | preferenceSave = saving, visits = model.visits + 1 }
        , Api.send "PUT" "/api/preferences" (Just (model.seed ++ "-preferences-" ++ String.fromInt model.visits)) (Just (Settings.encodePreferences model.settings)) (D.succeed ()) PreferencesSaved
        )

    else
        ( { model | preferenceSave = saving }, Cmd.none )



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        ShellMsg inner ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell
            in
            case address of
                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

                Just url ->
                    let
                        ( guard, guardCmd, change ) =
                            LeaveGuard.onUrlChange Route.target url model.guard

                        route =
                            Route.fromUrl url

                        ( entered, load ) =
                            enter { model | route = route, guard = guard, query = Maybe.withDefault "" url.query, shell = AppShell.setPage (navigation (context model) model.session model.exceptionCount) (Route.key route) shell, from = model.route }
                    in
                    if LeaveGuard.isOpen guard || (LeaveGuard.isDirty guard && change == Unchanged) then
                        -- the question is open, or "Stay" put the address back: the page stays as it is, with what was typed
                        ( { model | shell = shell, guard = guard }, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ] )

                    else
                        ( entered, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd, load ] )

        LinkClicked (Browser.Internal url) ->
            case LeaveGuard.request (Route.target url) model.guard of
                Proceed _ ->
                    follow (Browser.Internal url) model

                Hold guard cmd ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        LinkClicked request ->
            follow request model

        GuardMsg inner ->
            let
                ( guard, cmd, decision ) =
                    LeaveGuard.update inner model.guard
            in
            case decision of
                Just answer ->
                    -- "Leave": the draft is given up here
                    ( { model | guard = guard, orderForm = Nothing }, Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow identity answer guard ] )

                Nothing ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        OrderFormMsg inner ->
            case model.orderForm of
                Just page ->
                    let
                        ( next, cmd ) =
                            PageOrderForm.update (context model) inner page

                        updated =
                            { model | orderForm = Just next, guard = LeaveGuard.setDirty () (PageOrderForm.dirty next) model.guard }
                                |> expireOnMaybe (PageOrderForm.failure inner)
                    in
                    case PageOrderForm.saved inner of
                        Just detail ->
                            let
                                words =
                                    if model.route == Route.OrderEdit detail.id then
                                        FormWords.orderSaved

                                    else
                                        FormWords.orderCreated
                            in
                            ( { updated | flash = Just (words (Settings.locale model.settings) detail.number) }
                            , Cmd.batch [ Cmd.map OrderFormMsg cmd, Nav.pushUrl model.key (Route.toPath (Route.OrderShow detail.id)) ]
                            )

                        Nothing ->
                            ( updated, Cmd.map OrderFormMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        GotSession (Ok user) ->
            signedIn user { model | checking = False }

        GotSession (Err failure) ->
            ( { model | session = Remote.Failed (Api.failureProblem failure), checking = False }, Cmd.none )

        GotDemoUsers result ->
            -- Without --demo the server has no such list (404): the sign-in page then has none.
            ( { model | demoUsers = Remote.Loaded (Result.withDefault [] result) }, Cmd.none )

        SignInMsg PageSignIn.Submit ->
            ( { model | session = Remote.Loading, signInFailure = Nothing }
            , Api.send "POST" "/api/session" Nothing (Just (PageSignIn.credentials model.signIn)) Api.userDecoder SignedIn
            )

        SignInMsg inner ->
            PageSignIn.update inner model.signIn |> Tuple.mapBoth (\page -> { model | signIn = page }) (Cmd.map SignInMsg)

        SignedIn (Ok user) ->
            -- the form that had the focus is gone; the page, with what was typed in it, takes it
            signedIn user { model | signIn = PageSignIn.clearPassword model.signIn }
                |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Cmd.map ShellMsg (AppShell.goToContent model.shell) ])

        SignedIn (Err failure) ->
            ( { model | session = Remote.Failed (Api.failureProblem failure), signInFailure = Just failure }
            , Refused.focus [ ( "email", "sign-in-email" ), ( "password", "sign-in-password" ) ] (SignInMsg PageSignIn.Focused) failure
            )

        RequestSignOut ->
            ( { model | visits = model.visits + 1 }, Api.send "DELETE" "/api/session" (Just (model.seed ++ "-out-" ++ String.fromInt model.visits)) Nothing (D.succeed ()) SignedOut )

        UserMenuMsg inner ->
            let
                ( userMenu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = userMenu }, Cmd.map UserMenuMsg cmd )

        SwitchDemo email ->
            ( model
            , Api.send "POST" "/api/demo-session" Nothing (Just (E.object [ ( "email", E.string email ) ])) Api.userDecoder Switched
            )

        Switched (Ok user) ->
            -- As a sign-in: nothing of the old user's lists stays. The address stays when the new role may open it.
            -- (a driver sent to the dashboard lands on the run sheet: signedIn writes that address)
            signedIn user (forgetLists model |> (\fresh -> { fresh | route = Navigation.afterSwitch user.role fresh.route }))

        Switched (Err failure) ->
            ( expireFailure failure model, Cmd.none )

        SignedOut _ ->
            ( { model | session = Remote.NotAsked, signInFailure = Nothing } |> forgetLists, Cmd.none )

        DashboardMsg inner ->
            let
                ( page, cmd, address ) =
                    PageDashboard.update inner model.dashboard

                next =
                    expireOnMaybe (PageDashboard.failure inner) { model | dashboard = page }
            in
            case address of
                Just path ->
                    let
                        ( went, goCmd ) =
                            update (Go path) next
                    in
                    ( went, Cmd.batch [ Cmd.map DashboardMsg cmd, goCmd ] )

                Nothing ->
                    ( next, Cmd.map DashboardMsg cmd )

        OrdersMsg inner ->
            ordersStep model (Lists.update (Kinds.orders (Settings.zone model.settings) model.now) (place model Route.Orders) inner model.orders)

        OrdersBulkMsg inner ->
            let
                ( bulk, cmd, settled ) =
                    OrdersBulk.update (OrdersBulk.envFor (model.seed ++ "-" ++ String.fromInt model.visits) (context model) model.orders.list) inner model.ordersBulk

                ( next, more ) =
                    if settled then
                        update (OrdersMsg Lists.Settled) { model | ordersBulk = bulk }

                    else
                        ( { model | ordersBulk = bulk }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map OrdersBulkMsg cmd, more ] )

        MaintenanceMsg inner ->
            Maintenance.update (context model) inner model.maintenance
                |> (\( page, cmd ) -> ( expireOnMaybe (Maintenance.failure inner) { model | maintenance = page }, Cmd.map MaintenanceMsg cmd ))

        WorkOrdersMsg inner ->
            workOrdersUpdate inner model

        ReportsMsg inner ->
            reportsUpdate inner model

        PreferencesSaved result ->
            -- not saved on the server: the browser still has them, and the next change sends all three again
            case Preferences.sessionEnded result of
                Just failure ->
                    ( expireFailure failure { model | preferenceSave = Preferences.idle }, Cmd.none )

                Nothing ->
                    sendPreferences (Preferences.answered model.preferenceSave) model

        SettingsMsg inner ->
            settingsUpdate inner model

        GotDepots result ->
            ( { model | depots = Remote.settle model.depots (Result.mapError Api.failureProblem result) }, Cmd.none )

        ImportMsg inner ->
            importStep model (PageImport.update (context model) inner model.imports)

        AdminMsg inner ->
            adminStep model (AdminScreens.update (adminEnv model) (context model) inner model.admin)

        VehiclesMsg inner ->
            vehiclesStep model (VehicleScreens.update (vehiclesEnv model) (context model) inner model.vehicles)

        CustomersMsg inner ->
            customersStep model (CustomerPages.update (customersEnv model) (context model) inner model.customers)

        DriversMsg inner ->
            driversStep model (DriverScreens.update (driversEnv model) (context model) inner model.drivers)

        ExceptionsMsg inner ->
            let
                ( page, cmd, out ) =
                    PageExceptions.update (context model) inner model.exceptions
            in
            ( expireOnMaybe (PageExceptions.failure inner) { model | exceptions = page }
            , Cmd.batch
                [ Cmd.map ExceptionsMsg cmd
                , Maybe.map (Nav.replaceUrl model.key) out.address |> Maybe.withDefault Cmd.none
                , if out.countChanged then
                    loadCount

                  else
                    Cmd.none
                ]
            )

        GotCount (Ok page) ->
            ( { model | exceptionCount = Just page.total, shell = AppShell.setPage (navigation (context model) model.session (Just page.total)) (Route.key model.route) model.shell }, Cmd.none )

        GotCount (Err failure) ->
            ( expireFailure failure model, Cmd.none )

        RoutesMsg inner ->
            routesStep model (RoutePages.update (routesEnv model) (context model) inner model.routes)

        DriverMsg inner ->
            let
                ( driver, cmd, go ) =
                    DriverPages.update (model.seed ++ "-" ++ String.fromInt model.visits) (context model) inner model.driver
            in
            ( expireOnMaybe (DriverPages.failure inner) { model | driver = driver, guard = LeaveGuard.setDirty () (DriverPages.dirty driver) model.guard }
            , Cmd.batch [ Cmd.map DriverMsg cmd, Maybe.map (Nav.pushUrl model.key) go |> Maybe.withDefault Cmd.none ]
            )

        OrderMsg inner ->
            case model.order of
                Just page ->
                    let
                        ( next, cmd ) =
                            PageOrder.update (context model) inner page
                    in
                    ( { model | order = Just next } |> expireOnMaybe (PageOrder.failure inner), Cmd.map OrderMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        PrintNote ->
            ( model, printPage () )

        Go path ->
            case LeaveGuard.request path model.guard of
                Proceed _ ->
                    ( model, Nav.pushUrl model.key path )

                Hold guard cmd ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        Reload ->
            case model.route of
                Route.Orders ->
                    update (OrdersMsg Lists.Refresh) model

                _ ->
                    if List.member (Route.key model.route) [ "routes", "plan", "dispatch" ] then
                        update (RoutesMsg (RoutePages.reload model.route)) model

                    else
                        enter model

        SetLocale locale ->
            let
                next =
                    { model | settings = Settings.withLocale locale model.settings }
            in
            remember { next | routes = RoutePages.relocalise (context next) next.routes }

        SetMode mode ->
            remember { model | settings = Settings.withMode mode model.settings }

        SetDensity density ->
            remember { model | settings = Settings.withDensity density model.settings }

        Tick now ->
            ( { model | now = now, settings = Settings.withNow now model.settings }, Cmd.none )

        NoticesMsg inner ->
            let
                ( notices, cmd, go ) =
                    Notices.update inner model.notices
            in
            ( { model | notices = notices }
            , Cmd.batch [ Cmd.map NoticesMsg cmd, Maybe.map (Nav.pushUrl model.key) go |> Maybe.withDefault Cmd.none ]
            )

        GotWidth width ->
            ( { model | width = width }, Cmd.none )

        SearchMsg inner ->
            searchUpdate inner model

        PaletteMsg inner ->
            case Remote.toMaybe model.session of
                Just user ->
                    let
                        ( palette, cmd, out ) =
                            Palette.update (paletteEnv model user) inner model.palette

                        ( next, more ) =
                            perform out { model | palette = palette }
                    in
                    ( next, Cmd.batch [ Cmd.map PaletteMsg cmd, more ] )

                Nothing ->
                    ( model, Cmd.none )

        LiveMsg inner ->
            let
                ( next, cmd, refresh ) =
                    LiveRefresh.step inner model
            in
            Maybe.map (\page -> update page next |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])) refresh
                |> Maybe.withDefault ( next, cmd )


{-| What an item of the palette or a key does.
-}
perform : Palette.Out -> Model -> ( Model, Cmd Msg )
perform out model =
    case out of
        Palette.Stay ->
            ( model, Cmd.none )

        Palette.Expired failure ->
            ( expireFailure failure model, Cmd.none )

        Palette.Run (Palette.Open route) ->
            -- the palette and a key have no control that stays: the focus goes to the new page, unless a
            -- question about unsaved changes holds the person here
            update (Go (Route.toPath route)) model
                |> Tuple.mapSecond
                    (\cmd ->
                        if LeaveGuard.isDirty model.guard then
                            cmd

                        else
                            Cmd.batch [ cmd, Cmd.map ShellMsg (AppShell.goToContent model.shell) ]
                    )

        Palette.Run action ->
            update
                (case action of
                    Palette.Open route ->
                        Go (Route.toPath route)

                    Palette.SetLocale locale ->
                        SetLocale locale

                    Palette.SetMode mode ->
                        SetMode mode

                    Palette.SetDensity density ->
                        SetDensity density

                    Palette.ToggleLive ->
                        LiveMsg Live.toggle

                    Palette.SignOut ->
                        RequestSignOut

                    Palette.ToRoutes inner ->
                        RoutesMsg inner

                    Palette.ToExceptions inner ->
                        ExceptionsMsg inner
                )
                model


follow : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
follow request model =
    AppShell.follow request model.shell |> Tuple.mapBoth (\shell -> { model | shell = shell }) (Cmd.map ShellMsg)


signedIn : User -> Model -> ( Model, Cmd Msg )
signedIn user before =
    let
        -- someone else after a session that ended: nothing of the first person stays
        model =
            if before.lastUser == Nothing || before.lastUser == Just user.id then
                before

            else
                forgetLists before

        -- the same person with a form or a sequence that was being changed: the page stays as it was
        keepsDraft =
            LeaveGuard.isDirty model.guard && before.lastUser == Just user.id && home == model.route

        home =
            if user.role == "driver" && model.route == Route.Dashboard then
                Route.MyRoute

            else if user.role == "mechanic" && model.route == Route.Dashboard then
                Route.Maintenance

            else
                model.route

        next =
            { model | session = Remote.Loaded user, lastUser = Just user.id, signInFailure = Nothing, route = home, from = Route.NotFound, now = user.now, settings = Preferences.withSession user model.settings }

        framed =
            { next | shell = AppShell.setPage (navigation (context next) next.session next.exceptionCount) (Route.key home) next.shell }

        ( entered, load ) =
            if keepsDraft then
                ( framed, Cmd.none )

            else
                enter framed

        -- a person who never chose gets what the page shows, so that the server speaks the same language
        ( kept, keeping ) =
            if Preferences.chosen user then
                ( entered, savePreferences (E.encode 0 (Settings.encodePreferences entered.settings)) )

            else
                remember entered
    in
    ( kept
    , Cmd.batch
        [ load
        , keeping
        , Cmd.map NoticesMsg (Tuple.second (Notices.load model.notices))
        , if canSeeExceptions user then
            loadCount

          else
            Cmd.none
        , if home /= model.route then
            Nav.replaceUrl model.key (Route.toPath home)

          else
            Cmd.none
        ]
    )


{-| Load what the current route shows. Every entry starts a fresh request.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case Remote.toMaybe model.session of
        Nothing ->
            ( model, Cmd.none )

        Just user ->
            case model.route of
                Route.Dashboard ->
                    if List.member "report.read" user.permissions then
                        PageDashboard.enter model.dashboard
                            |> (\( page, cmd ) -> ( { model | dashboard = page }, Cmd.map DashboardMsg cmd ))

                    else
                        ( model, Cmd.none )

                Route.Orders ->
                    if user.role == "driver" || not (List.member "order.read" user.permissions) then
                        ( model, Cmd.none )

                    else
                        ordersStep model (Lists.enter (Kinds.orders (Settings.zone model.settings) model.now) (place model Route.Orders) model.orders)

                Route.OrderShow id ->
                    openOrder id model

                Route.DeliveryNote id ->
                    openOrder id model

                Route.OrderNew ->
                    openForm PageOrderForm.Create model

                Route.OrderEdit id ->
                    openForm (PageOrderForm.Edit id) model

                Route.OrderDuplicate id ->
                    openForm (PageOrderForm.Duplicate id) model

                Route.Exceptions ->
                    exceptionsEnter user model Nothing

                Route.ExceptionShow id ->
                    exceptionsEnter user model (Just id)

                Route.MyRoute ->
                    enterDriver model

                Route.MyStop _ ->
                    enterDriver model

                Route.MyCheck ->
                    enterDriver model

                Route.MyCloseOut ->
                    enterDriver model

                Route.RouteCloseOut _ ->
                    enterDriver model

                Route.RouteCheck _ ->
                    enterDriver model

                _ ->
                    enterScreens user model |> Maybe.withDefault (enterOther user model)


{-| The routes list, a route and its run sheet, for a person who may read routes.
-}
enterOther : User -> Model -> ( Model, Cmd Msg )
enterOther user model =
    let
        -- a driver reads the own route and its run sheet, never the day of a depot
        allowed =
            case ( user.role, model.route ) of
                ( "driver", Route.RouteShow _ ) ->
                    True

                ( "driver", Route.RunSheet _ ) ->
                    True

                ( role, _ ) ->
                    role /= "driver"
    in
    if allowed && List.member (Route.key model.route) [ "routes", "plan", "dispatch" ] && List.member "route.read" user.permissions then
        routesStep model (RoutePages.enter (routesEnv model) model.route model.routes)

    else
        ( model, Cmd.none )



-- EXCEPTIONS


canSeeExceptions : User -> Bool
canSeeExceptions user =
    user.role /= "driver" && List.member "exception.read" user.permissions


exceptionsEnter : User -> Model -> Maybe Int -> ( Model, Cmd Msg )
exceptionsEnter user model chosen =
    if canSeeExceptions user then
        PageExceptions.enter (Route.key model.from == "exceptions") chosen model.exceptions
            |> Tuple.mapBoth (\page -> { model | exceptions = page }) (Cmd.map ExceptionsMsg)

    else
        ( model, Cmd.none )



-- ORDER


enterDriver : Model -> ( Model, Cmd Msg )
enterDriver model =
    DriverPages.enter (model.seed ++ "-" ++ String.fromInt model.visits) model.route model.driver |> Tuple.mapBoth (\driver -> { model | driver = driver, guard = LeaveGuard.setDirty () False model.guard }) (Cmd.map DriverMsg)


{-| Every visit to an order starts its page afresh: the old page's dialog and toasts are gone,
and the page asks the server for the order.
-}
openOrder : Int -> Model -> ( Model, Cmd Msg )
openOrder id model =
    PageOrder.open (context model) (model.seed ++ "-" ++ String.fromInt model.visits) model.flash id
        |> Tuple.mapBoth (\shown -> { model | order = Just shown, visits = model.visits + 1, flash = Nothing }) (Cmd.map OrderMsg)


{-| Every visit to the form starts it afresh; nothing is dirty until the person types.
-}
openForm : PageOrderForm.Mode -> Model -> ( Model, Cmd Msg )
openForm mode model =
    let
        ( page, cmd ) =
            PageOrderForm.init (model.seed ++ "-" ++ String.fromInt model.visits) mode
    in
    ( { model | orderForm = Just page, visits = model.visits + 1, guard = LeaveGuard.setDirty () False model.guard }, Cmd.map OrderFormMsg cmd )



-- LISTS


routesStep : Model -> ( RoutePages.Model, Cmd RoutePages.Msg, Lists.Out ) -> ( Model, Cmd Msg )
routesStep model ( page, cmd, out ) =
    -- the sequence editor's unsaved draft is guarded like the order form's
    landList out { model | routes = page, guard = LeaveGuard.setDirty () (RoutePages.dirty model.route page) model.guard } (Cmd.map RoutesMsg cmd)


ordersStep : Model -> ( Lists.Page Order, Cmd (Lists.Msg Order), Lists.Out ) -> ( Model, Cmd Msg )
ordersStep model ( page, cmd, out ) =
    landList out { model | orders = page } (Cmd.map OrdersMsg cmd)



-- SUBSCRIPTIONS


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Time.every 30000 Tick
        , Sub.map LiveMsg (Live.subscriptions (Remote.toMaybe model.session /= Nothing) model.live)
        , Sub.map DriverMsg (DriverPages.subscriptions model.driver)
        , Browser.Events.onResize (\width _ -> GotWidth width)
        , case Remote.toMaybe model.session of
            Just user ->
                Sub.map PaletteMsg (Palette.subscription (paletteEnv model user) model.palette)

            Nothing ->
                Sub.none
        ]
