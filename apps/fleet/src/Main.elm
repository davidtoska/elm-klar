port module Main exposing (main)

import Api exposing (DemoUser, Failure, Order, Tiles, User, Vehicle)
import Api.Exceptions as ApiExceptions
import Browser
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Copy.OrderForm as FormWords
import DriverPages
import Html exposing (Html)
import Html.Keyed as Keyed
import Json.Decode as D
import Json.Encode as E
import Kinds
import Klar
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard exposing (Answer(..), Change(..))
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Klar.Spinner as Spinner
import Klar.Theme as Theme
import Lists
import Navigation
import Page.Dashboard as PageDashboard
import Page.Exceptions as PageExceptions
import Page.NoAccess as PageNoAccess
import Page.NotFound as PageNotFound
import Page.Order as PageOrder
import Page.OrderForm as PageOrderForm
import Page.Orders as PageOrders
import Page.Print.DeliveryNote as PageDeliveryNote
import Page.Settings as PageSettings
import Page.SignIn as PageSignIn
import Page.Vehicles as PageVehicles
import Preferences
import Route exposing (Route)
import RoutePages
import Task
import Time
import Url exposing (Url)


port savePreferences : String -> Cmd msg


port printPage : () -> Cmd msg



-- MODEL


type alias Model =
    { key : Nav.Key
    , route : Route
    , shell : AppShell.State String
    , settings : Settings.Settings
    , now : Time.Posix
    , userMenu : Menu.State
    , session : Remote User
    , checking : Bool
    , signIn : PageSignIn.Model
    , signInFailure : Maybe Failure
    , demoUsers : Remote (List DemoUser)
    , tiles : Remote Tiles
    , query : String
    , orders : Lists.Page Order
    , vehicles : Lists.Page Vehicle
    , routes : RoutePages.Model
    , exceptions : PageExceptions.Model
    , exceptionCount : Maybe Int
    , from : Route
    , driver : DriverPages.Model
    , seed : String
    , visits : Int
    , order : Maybe PageOrder.Model
    , orderForm : Maybe PageOrderForm.Model
    , guard : LeaveGuard.Guard () String
    , flash : Maybe String
    }


type Msg
    = ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | OrderFormMsg PageOrderForm.Msg
    | GotSession (Result Failure User)
    | GotDemoUsers (Result Failure (List DemoUser))
    | SignInMsg PageSignIn.Msg
    | SignedIn (Result Failure User)
    | RequestSignOut
    | UserMenuMsg Menu.Msg
    | SwitchDemo String
    | Switched (Result Failure User)
    | SignedOut (Result Failure ())
    | GotTiles (Result Failure Tiles)
    | OrdersMsg (Lists.Msg Order)
    | VehiclesMsg (Lists.Msg Vehicle)
    | RoutesMsg RoutePages.Msg
    | ExceptionsMsg PageExceptions.Msg
    | GotCount (Result Failure ApiExceptions.Page)
    | DriverMsg DriverPages.Msg
    | OrderMsg PageOrder.Msg
    | PrintNote
    | Go String
    | Reload
    | SetLocale Locale.Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density
    | Tick Time.Posix


main : Program D.Value Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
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
      , tiles = Remote.NotAsked
      , query = Maybe.withDefault "" url.query
      , orders = Lists.init (Kinds.orders Time.utc (Time.millisToPosix 0))
      , vehicles = Lists.init Kinds.vehicles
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
      }
    , Cmd.batch
        [ Api.get "/api/session" Api.userDecoder GotSession
        , Api.get "/api/demo-users" Api.demoUsersDecoder GotDemoUsers
        , Task.perform Tick Time.now
        ]
    )


remember : Model -> ( Model, Cmd Msg )
remember model =
    ( model, savePreferences (E.encode 0 (Settings.encodePreferences model.settings)) )


context : Model -> Context
context model =
    Context.make model.settings model.now


navigation : Context -> Remote User -> Maybe Int -> List (SideNav.Entry String Msg)
navigation ctx session openCount =
    Navigation.entries ctx (Remote.toMaybe session |> Maybe.map .role |> Maybe.withDefault "") openCount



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
                        ( guard, guardCmd, _ ) =
                            LeaveGuard.onUrlChange Route.target url model.guard

                        route =
                            Route.fromUrl url

                        ( entered, load ) =
                            enter { model | route = route, guard = guard, query = Maybe.withDefault "" url.query, shell = AppShell.setPage (navigation (context model) model.session model.exceptionCount) (Route.key route) shell, from = model.route }
                    in
                    if LeaveGuard.isOpen guard then
                        -- the question is open: the page stays as it is until the person answers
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
            signedIn user { model | signIn = PageSignIn.clearPassword model.signIn }

        SignedIn (Err failure) ->
            ( { model | session = Remote.Failed (Api.failureProblem failure), signInFailure = Just failure }, Cmd.none )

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

        GotTiles result ->
            ( { model | tiles = Remote.settle model.tiles (Result.mapError Api.failureProblem result) }
                |> expireOn result
            , Cmd.none
            )

        OrdersMsg inner ->
            ordersStep model (Lists.update (Kinds.orders (Settings.zone model.settings) model.now) (place model Route.Orders) inner model.orders)

        VehiclesMsg inner ->
            vehiclesStep model (Lists.update Kinds.vehicles (place model Route.Vehicles) inner model.vehicles)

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
            ( expireOnMaybe (DriverPages.failure inner) { model | driver = driver }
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

                Route.Vehicles ->
                    update (VehiclesMsg Lists.Refresh) model

                _ ->
                    if List.member (Route.key model.route) [ "routes", "plan" ] then
                        update (RoutesMsg (RoutePages.reload model.route)) model

                    else
                        enter model

        SetLocale locale ->
            remember { model | settings = Settings.withLocale locale model.settings }

        SetMode mode ->
            remember { model | settings = Settings.withMode mode model.settings }

        SetDensity density ->
            remember { model | settings = Settings.withDensity density model.settings }

        Tick now ->
            ( { model | now = now, settings = Settings.withNow now model.settings }, Cmd.none )


follow : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
follow request model =
    AppShell.follow request model.shell |> Tuple.mapBoth (\shell -> { model | shell = shell }) (Cmd.map ShellMsg)


{-| A 401 from any request ends the session in the client too.
-}
expireOn : Result Failure a -> Model -> Model
expireOn result model =
    case result of
        Err failure ->
            expireFailure failure model

        Ok _ ->
            model


expireOnMaybe : Maybe Failure -> Model -> Model
expireOnMaybe failure model =
    Maybe.map (\f -> expireFailure f model) failure |> Maybe.withDefault model


expireFailure : Failure -> Model -> Model
expireFailure failure model =
    if failure.status == 401 then
        { model | session = Remote.Failed (Api.failureProblem failure), signInFailure = Just failure }

    else
        model


{-| Nothing the last user loaded stays: sign-out and the demo switch start from empty lists.
-}
forgetLists : Model -> Model
forgetLists model =
    { model
        | tiles = Remote.NotAsked
        , orders = Lists.init (Kinds.orders Time.utc model.now)
        , vehicles = Lists.init Kinds.vehicles
        , routes = RoutePages.init
        , exceptions = PageExceptions.init model.seed
        , exceptionCount = Nothing
        , driver = DriverPages.init
        , order = Nothing
        , orderForm = Nothing
        , flash = Nothing
    }


signedIn : User -> Model -> ( Model, Cmd Msg )
signedIn user model =
    let
        home =
            if user.role == "driver" && model.route == Route.Dashboard then
                Route.MyRoute

            else
                model.route

        next =
            { model | session = Remote.Loaded user, signInFailure = Nothing, route = home, from = Route.NotFound, now = user.now, settings = Preferences.withSession user model.settings }

        ( entered, load ) =
            enter { next | shell = AppShell.setPage (navigation (context next) next.session next.exceptionCount) (Route.key home) next.shell }
    in
    ( entered
    , Cmd.batch
        [ load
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
            let
                staff =
                    user.role /= "driver"
            in
            case model.route of
                Route.Dashboard ->
                    if staff then
                        ( { model | tiles = Remote.refresh model.tiles }
                        , Api.get "/api/dashboard?days=30" Api.dashboardDecoder GotTiles
                        )

                    else
                        ( model, Cmd.none )

                Route.Orders ->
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

                Route.Vehicles ->
                    if staff then
                        vehiclesStep model (Lists.enter Kinds.vehicles (place model Route.Vehicles) model.vehicles)

                    else
                        ( model, Cmd.none )

                Route.Exceptions ->
                    exceptionsEnter user model Nothing

                Route.ExceptionShow id ->
                    exceptionsEnter user model (Just id)

                Route.MyRoute ->
                    enterDriver model

                Route.MyStop _ ->
                    enterDriver model

                _ ->
                    -- the routes list, a route and its run sheet, for a person who may read routes
                    if List.member (Route.key model.route) [ "routes", "plan" ] && List.member "route.read" user.permissions then
                        routesStep model (RoutePages.enter (routesEnv model) model.route model.routes)

                    else
                        ( model, Cmd.none )



-- EXCEPTIONS


canSeeExceptions : User -> Bool
canSeeExceptions user =
    user.role /= "driver" && List.member "exception.read" user.permissions


loadCount : Cmd Msg
loadCount =
    Api.get "/api/exceptions?status=open,acknowledged&depot=mine&pageSize=1" ApiExceptions.pageDecoder GotCount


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
    DriverPages.enter model.route model.driver |> Tuple.mapBoth (\driver -> { model | driver = driver }) (Cmd.map DriverMsg)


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


routesEnv : Model -> RoutePages.Env
routesEnv model =
    { zone = Settings.zone model.settings, now = model.now, seed = model.seed ++ "-" ++ String.fromInt model.visits, place = place model Route.Routes }


routesStep : Model -> ( RoutePages.Model, Cmd RoutePages.Msg, Lists.Out ) -> ( Model, Cmd Msg )
routesStep model ( page, cmd, out ) =
    -- the sequence editor's unsaved draft is guarded like the order form's
    landList out { model | routes = page, guard = LeaveGuard.setDirty () (RoutePages.dirty model.route page) model.guard } (Cmd.map RoutesMsg cmd)


place : Model -> Route -> Lists.Place
place model route =
    { onRoute = model.route == route, query = model.query }


ordersStep : Model -> ( Lists.Page Order, Cmd (Lists.Msg Order), Lists.Out ) -> ( Model, Cmd Msg )
ordersStep model ( page, cmd, out ) =
    landList out { model | orders = page } (Cmd.map OrdersMsg cmd)


vehiclesStep : Model -> ( Lists.Page Vehicle, Cmd (Lists.Msg Vehicle), Lists.Out ) -> ( Model, Cmd Msg )
vehiclesStep model ( page, cmd, out ) =
    landList out { model | vehicles = page } (Cmd.map VehiclesMsg cmd)


{-| What a list asks of Main: remember the query, write the address, end a session that the
server ended.
-}
landList : Lists.Out -> Model -> Cmd Msg -> ( Model, Cmd Msg )
landList out model cmd =
    ( { model | query = out.query } |> expireOnMaybe out.expired
    , Cmd.batch [ cmd, Maybe.map (Nav.replaceUrl model.key) out.address |> Maybe.withDefault Cmd.none ]
    )



-- SUBSCRIPTIONS


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch [ Time.every 30000 Tick, Sub.map DriverMsg (DriverPages.subscriptions model.driver) ]



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title = pageName model ++ " · Fleet"
    , body =
        case ( model.session, model.route, model.order ) of
            ( Remote.Loaded _, Route.DeliveryNote _, Just page ) ->
                -- The print document: no shell, light mode whatever the person's mode (COMMON 1.19).
                let
                    light =
                        Settings.withMode Theme.Light model.settings
                in
                [ Klar.stylesheetFor light
                , PageDeliveryNote.view (Context.make light model.now) { detail = PageOrder.loaded page, onPrint = PrintNote, onRetry = Reload }
                ]

            ( Remote.Loaded _, Route.PlanSheets _ _, _ ) ->
                let
                    light =
                        Settings.withMode Theme.Light model.settings
                in
                [ Klar.stylesheetFor light, RoutePages.print (Context.make light model.now) model.route { onPrint = PrintNote, onRetry = Reload } model.routes ]

            ( Remote.Loaded _, Route.RunSheet _, _ ) ->
                let
                    light =
                        Settings.withMode Theme.Light model.settings
                in
                [ Klar.stylesheetFor light, RoutePages.print (Context.make light model.now) model.route { onPrint = PrintNote, onRetry = Reload } model.routes ]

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
         , AppShell.overlays (orderOverlays model ctx ++ [ LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard ])
         ]
            ++ Navigation.chrome ctx { onLocale = SetLocale, onSignOut = RequestSignOut }
            ++ menu
        )
        -- Keyed by the page's address: a page never reuses the DOM of another, so an event of the
        -- page that was left (a blur of a form field) cannot reach the page that replaced it.
        [ Keyed.node "div" [] [ ( Route.toPath model.route, pageView model user ) ] ]


orderOverlays : Model -> Context -> List (Overlay.Overlay Msg)
orderOverlays model ctx =
    case ( model.route, model.order ) of
        ( Route.OrderShow _, Just page ) ->
            List.map (Overlay.map OrderMsg) (PageOrder.overlays ctx page)

        _ ->
            if Route.key model.route == "exceptions" then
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
                    { context = ctx, canResolve = List.member "exception.resolve" user.permissions, canExport = List.member "export.csv" user.permissions }
                    model.exceptions
                    |> Html.map ExceptionsMsg
                )

        routePage =
            only (List.member "route.read" user.permissions) (RoutePages.view ctx user.permissions model.route model.routes |> Html.map RoutesMsg)
    in
    case model.route of
        Route.Dashboard ->
            only staff (PageDashboard.view { context = ctx, userName = user.name, tiles = model.tiles, onReload = Reload })

        Route.Orders ->
            PageOrders.view { context = ctx, page = model.orders, toMsg = OrdersMsg, onOpen = Go, canWrite = List.member "order.write" user.permissions }

        Route.OrderNew ->
            formPage

        Route.OrderEdit _ ->
            formPage

        Route.OrderDuplicate _ ->
            formPage

        Route.OrderShow _ ->
            case model.order of
                Just page ->
                    PageOrder.view ctx user.permissions page |> Html.map OrderMsg

                Nothing ->
                    PageNotFound.view ctx

        Route.Routes ->
            routePage

        Route.RouteShow _ ->
            routePage

        Route.RouteSequence _ ->
            routePage

        Route.Plan _ _ ->
            routePage

        Route.Exceptions ->
            exceptionPage

        Route.ExceptionShow _ ->
            exceptionPage

        Route.Vehicles ->
            only staff (PageVehicles.view { context = ctx, page = model.vehicles, toMsg = VehiclesMsg })

        Route.MyRoute ->
            driverPage

        Route.MyStop _ ->
            driverPage

        Route.Settings ->
            PageSettings.view { context = ctx, setLocale = SetLocale, setMode = SetMode, setDensity = SetDensity }

        _ ->
            -- the print documents have no shell, and an unknown address is not found
            PageNotFound.view ctx
