port module Main exposing (main)

import AdminScreens
import Api exposing (Order, User)
import Browser
import Browser.Dom
import Browser.Events
import Browser.Navigation as Nav
import Copy.OrderForm as FormWords
import CustomerPages
import DriverPages
import DriverScreens
import Enter exposing (canSeeExceptions, enter, ordersStep, routesStep)
import Json.Decode as D
import Json.Encode as E
import Kinds
import Klar.Api as KlarApi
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
import Reset exposing (adminStep, customersStep, driversStep, expireFailure, expireOnMaybe, forgetLists, importStep, reportsUpdate, searchUpdate, settingsUpdate, vehiclesStep, workOrdersUpdate)
import Route exposing (Route)
import RoutePages
import Task
import Time
import Transport
import Types exposing (Model, Msg(..), adminEnv, context, customersEnv, driversEnv, isOfRoute, isOfSession, navigation, paletteEnv, place, routesEnv, vehiclesEnv)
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

        seed =
            D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "page"
    in
    ( { key = key
      , route = route
      , shell = AppShell.init { id = "fleet-shell", key = key, url = url }
      , settings = Preferences.fromFlags flags
      , browser = Preferences.fromBrowser flags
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
      , ordersBulk = OrdersBulk.init (seed ++ "-0-bulk")
      , vehicles = VehicleScreens.init
      , maintenance = Maintenance.init
      , workOrders = WorkOrderScreens.init
      , reports = ReportScreens.init
      , admin = AdminScreens.init
      , imports = PageImport.init ""
      , ownSettings = PageSettings.init (seed ++ "-0-settings")
      , preferenceSave = Preferences.idle
      , depots = Remote.NotAsked
      , customers = CustomerPages.init
      , drivers = DriverScreens.init
      , routes = RoutePages.init
      , exceptions = PageExceptions.init (seed ++ "-0-exceptions")
      , exceptionCount = Nothing
      , from = Route.NotFound
      , driver = DriverPages.init
      , seed = seed
      , visits = 0
      , keys = KlarApi.keys seed
      , person = 0
      , signIns = 0
      , order = Nothing
      , orderForm = Nothing
      , guard = LeaveGuard.initAt "leave-dialog" key Route.target url
      , flash = Nothing
      , live = Live.init
      , notices = Notices.init (KlarApi.keys (seed ++ "-notices"))
      , palette = Palette.init
      , search = PageSearch.init
      , lastUser = Nothing
      , refusal = Nothing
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
        let
            ( keys, request ) =
                KlarApi.savePreferences model.settings model.keys
        in
        ( { model | preferenceSave = saving, keys = keys }, Transport.send (Settings.locale model.settings) request PreferencesSaved )

    else
        ( { model | preferenceSave = saving }, Cmd.none )



-- UPDATE


{-| Every command is marked with the person it was sent for. What comes back to the pages after somebody
else has signed in is dropped: the saved views and the inbox of the one before must be neither shown nor
saved. An old save of the preferences only gives its key back. The mark counts the sign-ins too: the same
person gets every answer, but a 401 from before the last sign-in, and the answer to a sign-out from before it,
are about a session that is gone, and do not end the new one. What the 401 was the answer to is asked for
again, unless the page holds unsaved changes. The route is there for an answer about one record that comes when another
one is open: it is dropped as well.
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        ( next, cmd ) =
            step msg model
    in
    ( next, Cmd.map (From { person = next.person, signIns = next.signIns, route = next.route }) cmd )


step : Msg -> Model -> ( Model, Cmd Msg )
step msg model =
    case msg of
        From mark inner ->
            case ( mark.person == model.person && (mark.route == model.route || not (isOfRoute inner)), inner ) of
                ( _, SignedOut reply ) ->
                    if mark.signIns == model.signIns then
                        step inner model

                    else
                        -- it ended a session that is over: whoever is here has signed in since
                        ( { model | keys = Tuple.first (KlarApi.settle reply model.keys) }, Cmd.none )

                ( True, _ ) ->
                    let
                        ( next, cmd ) =
                            step inner model
                    in
                    case ( mark.signIns == model.signIns, Remote.toMaybe model.session, next.session ) of
                        ( False, Just _, Remote.Failed _ ) ->
                            let
                                kept =
                                    { next | session = model.session, signInFailure = model.signInFailure }
                            in
                            if LeaveGuard.isDirty model.guard then
                                ( kept, cmd )

                            else
                                enter kept |> Tuple.mapSecond (\load -> Cmd.batch [ cmd, load ])

                        _ ->
                            ( next, cmd )

                ( False, PreferencesSaved reply ) ->
                    ( { model | keys = Tuple.first (KlarApi.settle reply model.keys) }, Cmd.none )

                ( False, Switched (Err _) ) ->
                    ( model, Cmd.none )

                ( False, _ ) ->
                    if isOfSession inner then
                        ( model, Cmd.none )

                    else
                        step inner model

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
                            enter { model | route = route, guard = guard, query = Maybe.withDefault "" url.query, shell = AppShell.setPage (navigation (context model) model.session model.exceptionCount) (Route.key route) shell, from = model.route, refusal = Nothing }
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
            ( { model | session = Remote.Failed failure, checking = False }, Cmd.none )

        GotDemoUsers result ->
            -- Without --demo the server has no such list (404): the sign-in page then has none.
            ( { model | demoUsers = Remote.Loaded (Result.withDefault [] result) }, Cmd.none )

        SignInMsg PageSignIn.Submit ->
            ( { model | session = Remote.Loading, signInFailure = Nothing }
            , Transport.send (Settings.locale model.settings) (KlarApi.query "/api/session" (PageSignIn.credentials model.signIn) Api.userDecoder) SignedIn
            )

        SignInMsg inner ->
            PageSignIn.update inner model.signIn |> Tuple.mapBoth (\page -> { model | signIn = page }) (Cmd.map SignInMsg)

        SignedIn (Ok user) ->
            -- the form that had the focus is gone; the page, with what was typed in it, takes it
            signedIn user { model | signIn = PageSignIn.clearPassword model.signIn }
                |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Cmd.map ShellMsg (AppShell.goToContent model.shell) ])

        SignedIn (Err failure) ->
            ( { model | session = Remote.Failed failure, signInFailure = Just failure }
            , Refused.focus [ ( "email", "sign-in-email" ), ( "password", "sign-in-password" ) ] (SignInMsg PageSignIn.Focused) failure
            )

        RequestSignOut ->
            Api.write (Settings.locale model.settings) { method = "DELETE", url = "/api/session", body = Nothing } (D.succeed ()) SignedOut model.keys
                |> Tuple.mapFirst (\keys -> { model | keys = keys, refusal = Nothing })

        UserMenuMsg inner ->
            let
                ( userMenu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = userMenu }, Cmd.map UserMenuMsg cmd )

        SwitchDemo email ->
            ( { model | refusal = Nothing }
            , Transport.send (Settings.locale model.settings) (KlarApi.query "/api/demo-session" (E.object [ ( "email", E.string email ) ]) Api.userDecoder) Switched
            )

        Switched (Ok user) ->
            -- As a sign-in: nothing of the old user's lists stays. The address stays when the new role may open it.
            -- (a driver sent to the dashboard lands on the run sheet: signedIn writes that address)
            signedIn user (forgetLists model |> (\fresh -> { fresh | route = Navigation.afterSwitch user.role fresh.route }))

        Switched (Err failure) ->
            ( if KlarApi.sessionEnded failure then
                expireFailure failure model

              else
                { model | refusal = Just (Navigation.SwitchFailed failure) }
            , Cmd.none
            )

        SignedOut reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }

                left =
                    forgetLists { settled | session = Remote.NotAsked, signInFailure = Nothing }
            in
            case ( result, Remote.toMaybe model.session ) of
                ( Err failure, Just _ ) ->
                    if KlarApi.sessionEnded failure then
                        ( left, Cmd.none )

                    else
                        -- the cookie still opens the session: nothing is given up, neither the page nor what a driver recorded offline
                        ( { settled | refusal = Just (Navigation.SignOutFailed failure) }, Cmd.none )

                _ ->
                    ( left, Cmd.none )

        RefusalRead ->
            ( { model | refusal = Nothing }, Cmd.map ShellMsg (AppShell.goToContent model.shell) )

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
                            step (Go path) next
                    in
                    ( went, Cmd.batch [ Cmd.map DashboardMsg cmd, goCmd ] )

                Nothing ->
                    ( next, Cmd.map DashboardMsg cmd )

        OrdersMsg inner ->
            ordersStep model (Lists.update (Kinds.orders (Settings.zone model.settings) model.now) (place model Route.Orders) inner model.orders)

        OrdersBulkMsg inner ->
            let
                ( bulk, cmd, settled ) =
                    OrdersBulk.update (OrdersBulk.envFor (context model) model.orders.list) inner model.ordersBulk

                ( next, more ) =
                    if settled then
                        step (OrdersMsg Lists.Settled) { model | ordersBulk = bulk }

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

        PreferencesSaved reply ->
            -- not saved on the server: the browser still has them, and the next change sends all three again
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( expireFailure failure { settled | preferenceSave = Preferences.idle }, Cmd.none )

                    else
                        sendPreferences (Preferences.answered model.preferenceSave) settled

                Ok () ->
                    sendPreferences (Preferences.answered model.preferenceSave) settled

        SettingsMsg inner ->
            settingsUpdate inner model

        GotDepots result ->
            ( { model | depots = Remote.settle model.depots result }, Cmd.none )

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
                    DriverPages.update (Types.seedOf model) (context model) inner model.driver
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
                    step (OrdersMsg Lists.Refresh) model

                _ ->
                    if List.member (Route.key model.route) [ "routes", "plan", "dispatch" ] then
                        step (RoutesMsg (RoutePages.reload model.route)) model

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
                    Notices.update (context model) inner model.notices
            in
            ( { model | notices = notices } |> expireOnMaybe (Notices.failure inner)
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
            Maybe.map (\page -> step page next |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])) refresh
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
            step (Go (Route.toPath route)) model
                |> Tuple.mapSecond
                    (\cmd ->
                        if LeaveGuard.isDirty model.guard then
                            cmd

                        else
                            Cmd.batch [ cmd, Cmd.map ShellMsg (AppShell.goToContent model.shell) ]
                    )

        Palette.Run action ->
            step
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

        ( notices, noticesCmd ) =
            Notices.load model.notices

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
            { model | notices = notices, session = Remote.Loaded user, signIns = model.signIns + 1, lastUser = Just user.id, signInFailure = Nothing, refusal = Nothing, route = home, from = Route.NotFound, now = user.now, settings = Preferences.withSession model.browser user model.settings }

        framed =
            { next | shell = AppShell.setPage (navigation (context next) next.session next.exceptionCount) (Route.key home) next.shell }

        ( entered, load ) =
            if keepsDraft then
                ( framed, Cmd.none )

            else
                enter framed
    in
    ( entered
    , Cmd.batch
        [ load
        , -- for the sign-in page and the language of the document
          savePreferences (E.encode 0 (Settings.encodePreferences entered.settings))
        , Cmd.map NoticesMsg noticesCmd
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
