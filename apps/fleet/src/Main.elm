port module Main exposing (main)

import Api exposing (DemoUser, Failure, Order, Paged, Tiles, User, Vehicle)
import Browser
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Lists
import Navigation
import Page.Dashboard as PageDashboard
import Page.NoAccess as PageNoAccess
import Page.NotFound as PageNotFound
import Page.Order as PageOrder
import Page.Orders as PageOrders
import Page.Print.DeliveryNote as PageDeliveryNote
import Page.Settings as PageSettings
import Page.SignIn as PageSignIn
import Page.Vehicles as PageVehicles
import Preferences
import Route exposing (Route)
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
    , email : String
    , password : PasswordInput.State
    , signInFailure : Maybe Failure
    , demoUsers : Remote (List DemoUser)
    , tiles : Remote Tiles
    , query : String
    , orders : ServerList.State Int Order
    , ordersStatus : Select.State String
    , ordersWindow : ( Int, Maybe String )
    , vehicles : ServerList.State Int Vehicle
    , vehiclesStatus : Select.State String
    , seed : String
    , visits : Int
    , order : Maybe PageOrder.Model
    }


type Msg
    = ShellMsg AppShell.Msg
    | GotSession (Result Failure User)
    | GotDemoUsers (Result Failure (List DemoUser))
    | EmailChanged String
    | PickDemoUser String
    | PasswordMsg PasswordInput.Msg
    | SubmitSignIn
    | SignedIn (Result Failure User)
    | RequestSignOut
    | UserMenuMsg Menu.Msg
    | SwitchDemo String
    | Switched (Result Failure User)
    | SignedOut (Result Failure ())
    | GotTiles (Result Failure Tiles)
    | OrdersMsg (ServerList.Msg Order)
    | OrdersStatus (Select.Msg String)
    | AllDates
    | QuickFilter String
    | GotOrders ServerList.Request (Result Failure (Paged Order))
    | VehiclesMsg (ServerList.Msg Vehicle)
    | VehiclesStatus (Select.Msg String)
    | GotVehicles ServerList.Request (Result Failure (Paged Vehicle))
    | OrderMsg PageOrder.Msg
    | PrintNote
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
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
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
      , email = ""
      , password = PasswordInput.init "sign-in-password"
      , signInFailure = Nothing
      , demoUsers = Remote.Loading
      , tiles = Remote.NotAsked
      , query = Maybe.withDefault "" url.query
      , orders = newList "orders" [ "status", "window", "from", "to" ]
      , ordersStatus = Select.init "orders-status"
      , ordersWindow = ( 0, Nothing )
      , vehicles = newList "vehicles" [ "status" ]
      , vehiclesStatus = Select.init "vehicles-status"
      , seed = D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "page"
      , visits = 0
      , order = Nothing
      }
    , Cmd.batch
        [ Api.get "/api/session" Api.userDecoder GotSession
        , Api.get "/api/demo-users" Api.demoUsersDecoder GotDemoUsers
        , Task.perform Tick Time.now
        ]
    )


{-| A server list with the page's own parameters declared. `ServerList.init` always returns a
first request: before sign-in only its state is kept; `enter` asks when the page may ask.
-}
newList : String -> List String -> ServerList.State Int row
newList name paramNames =
    (ServerList.init name []).state |> ServerList.setParamNames paramNames


remember : Model -> ( Model, Cmd Msg )
remember model =
    ( model, savePreferences (E.encode 0 (Settings.encodePreferences model.settings)) )


context : Model -> Context
context model =
    Context.make model.settings model.now


navigation : Context -> Remote User -> List (SideNav.Entry String Msg)
navigation ctx session =
    Navigation.entries ctx (Remote.toMaybe session |> Maybe.map .role |> Maybe.withDefault "")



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
                        route =
                            Route.fromUrl url

                        ( entered, load ) =
                            enter { model | route = route, query = Maybe.withDefault "" url.query, shell = AppShell.setPage (navigation (context model) model.session) (Route.key route) shell }
                    in
                    ( entered, Cmd.batch [ Cmd.map ShellMsg cmd, load ] )

        GotSession (Ok user) ->
            signedIn user model

        GotSession (Err failure) ->
            ( { model | session = Remote.Failed (Api.failureProblem failure) }, Cmd.none )

        GotDemoUsers result ->
            -- Without --demo the server has no such list (404): the sign-in page then has none.
            ( { model | demoUsers = Remote.Loaded (Result.withDefault [] result) }, Cmd.none )

        EmailChanged email ->
            ( { model | email = email }, Cmd.none )

        PickDemoUser email ->
            ( { model | email = email }, Klar.focus "sign-in-password" Reload )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd )

        SubmitSignIn ->
            ( { model | session = Remote.Loading, signInFailure = Nothing }
            , Api.send "POST"
                "/api/session"
                Nothing
                (Just (E.object [ ( "email", E.string model.email ), ( "password", E.string (PasswordInput.value model.password) ) ]))
                Api.userDecoder
                SignedIn
            )

        SignedIn (Ok user) ->
            signedIn user { model | password = PasswordInput.clear model.password }

        SignedIn (Err failure) ->
            ( { model | session = Remote.Failed (Api.failureProblem failure), signInFailure = Just failure }, Cmd.none )

        RequestSignOut ->
            ( model, Api.send "DELETE" "/api/session" Nothing Nothing (D.succeed ()) SignedOut )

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
            let
                fresh =
                    forgetLists model

                allowed =
                    user.role /= "driver" || List.member fresh.route [ Route.Orders, Route.Settings, Route.NotFound ] || isOrderRoute fresh.route

                kept =
                    if allowed then
                        fresh

                    else
                        { fresh | route = Route.Dashboard }

                ( next, cmd ) =
                    signedIn user kept
            in
            ( next
            , Cmd.batch [ cmd, redirect model.key allowed next.route ]
            )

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
            followOrders model (ServerList.update inner model.orders)

        OrdersStatus inner ->
            let
                ( status, cmd, step ) =
                    withStatus inner model.ordersStatus model.orders
            in
            followOrders { model | ordersStatus = status } step
                |> Tuple.mapSecond (\more -> Cmd.batch [ Cmd.map OrdersStatus cmd, more ])

        QuickFilter name ->
            followOrders model (ServerList.setParams (Lists.quick (Settings.zone model.settings) model.now name (ServerList.params model.orders)) model.orders)

        AllDates ->
            followOrders model (ServerList.setParams (Api.withParam "window" (Just "all") (ServerList.params model.orders)) model.orders)

        GotOrders request result ->
            case Lists.answer request result of
                Ok inner ->
                    followOrders { model | ordersWindow = windowOf result } (ServerList.update inner model.orders)

                Err failure ->
                    ( expireFailure failure model, Cmd.none )

        VehiclesMsg inner ->
            followVehicles model (ServerList.update inner model.vehicles)

        VehiclesStatus inner ->
            let
                ( status, cmd, step ) =
                    withStatus inner model.vehiclesStatus model.vehicles
            in
            followVehicles { model | vehiclesStatus = status } step
                |> Tuple.mapSecond (\more -> Cmd.batch [ Cmd.map VehiclesStatus cmd, more ])

        GotVehicles request result ->
            case Lists.answer request result of
                Ok inner ->
                    followVehicles model (ServerList.update inner model.vehicles)

                Err failure ->
                    ( expireFailure failure model, Cmd.none )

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

        Reload ->
            case model.route of
                Route.Orders ->
                    followOrders model (ServerList.refresh model.orders)

                Route.Vehicles ->
                    followVehicles model (ServerList.refresh model.vehicles)

                _ ->
                    enter model

        SetLocale locale ->
            remember { model | settings = Settings.withLocale locale model.settings }

        SetMode mode ->
            remember { model | settings = Settings.withMode mode model.settings }

        SetDensity density ->
            remember { model | settings = Settings.withDensity density model.settings }

        Tick now ->
            ( { model | now = now, settings = Settings.withNow now model.settings }, Cmd.none )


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


redirect : Nav.Key -> Bool -> Route -> Cmd msg
redirect key allowed route =
    if allowed then
        Cmd.none

    else
        Nav.replaceUrl key (Route.toPath route)


{-| Nothing the last user loaded stays: sign-out and the demo switch start from empty lists.
-}
forgetLists : Model -> Model
forgetLists model =
    { model
        | tiles = Remote.NotAsked
        , orders = newList "orders" [ "status", "window", "from", "to" ]
        , ordersStatus = Select.init "orders-status"
        , ordersWindow = ( 0, Nothing )
        , vehicles = newList "vehicles" [ "status" ]
        , vehiclesStatus = Select.init "vehicles-status"
        , order = Nothing
    }


signedIn : User -> Model -> ( Model, Cmd Msg )
signedIn user model =
    let
        home =
            if user.role == "driver" && model.route == Route.Dashboard then
                Route.Orders

            else
                model.route

        next =
            { model | session = Remote.Loaded user, signInFailure = Nothing, route = home, now = user.now, settings = Preferences.withSession user model.settings }

        ( entered, load ) =
            enter { next | shell = AppShell.setPage (navigation (context next) next.session) (Route.key home) next.shell }
    in
    ( entered
    , Cmd.batch
        [ load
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
                    followOrders model (ServerList.fromQueryString model.query model.orders)

                Route.OrderShow id ->
                    openOrder id model

                Route.DeliveryNote id ->
                    openOrder id model

                Route.Vehicles ->
                    if staff then
                        followVehicles model (ServerList.fromQueryString model.query model.vehicles)

                    else
                        ( model, Cmd.none )

                Route.Settings ->
                    ( model, Cmd.none )

                Route.NotFound ->
                    ( model, Cmd.none )



-- ORDER


isOrderRoute : Route -> Bool
isOrderRoute route =
    List.member (Route.key route) [ "orders" ] && route /= Route.Orders


{-| Every visit to an order starts its page afresh: the old page's dialog and toasts are gone,
and the page asks the server for the order.
-}
openOrder : Int -> Model -> ( Model, Cmd Msg )
openOrder id model =
    let
        ( page, cmd ) =
            PageOrder.init (model.seed ++ "-" ++ String.fromInt model.visits) id
    in
    ( { model | order = Just page, visits = model.visits + 1 }, Cmd.map OrderMsg cmd )



-- LISTS


windowOf : Result Failure (Paged a) -> ( Int, Maybe String )
windowOf result =
    case result of
        Ok paged ->
            ( paged.windowDays, paged.windowFrom )

        Err _ ->
            ( 0, Nothing )


followOrders : Model -> ServerList.Step Int Order -> ( Model, Cmd Msg )
followOrders model step =
    let
        done =
            Lists.follow
                { path = Route.toPath Route.Orders
                , onRoute = model.route == Route.Orders
                , current = model.query
                , toMsg = OrdersMsg
                , fetch = \request -> Api.get (Api.listUrl "orders" request) (Api.pagedDecoder Api.orderDecoder) (GotOrders request)
                }
                step
    in
    ( { model | orders = done.state, ordersStatus = Select.setValue done.status model.ordersStatus, query = done.query }
    , Cmd.batch [ done.cmd, writeAddress model done.address ]
    )


followVehicles : Model -> ServerList.Step Int Vehicle -> ( Model, Cmd Msg )
followVehicles model step =
    let
        done =
            Lists.follow
                { path = Route.toPath Route.Vehicles
                , onRoute = model.route == Route.Vehicles
                , current = model.query
                , toMsg = VehiclesMsg
                , fetch = \request -> Api.get (Api.listUrl "vehicles" request) (Api.pagedDecoder Api.vehicleDecoder) (GotVehicles request)
                }
                step
    in
    ( { model | vehicles = done.state, vehiclesStatus = Select.setValue done.status model.vehiclesStatus, query = done.query }
    , Cmd.batch [ done.cmd, writeAddress model done.address ]
    )


{-| The status control changed: the list takes the new status as its own parameter (and goes back to
page 1). A message that left the value as it was only opens or closes the control and asks nothing.
-}
withStatus : Select.Msg String -> Select.State String -> ServerList.State Int row -> ( Select.State String, Cmd (Select.Msg String), ServerList.Step Int row )
withStatus inner select list =
    let
        ( status, cmd ) =
            Select.update inner select
    in
    if Select.value status /= Select.value select then
        ( status, cmd, ServerList.setParams (Api.withParam "status" (Select.value status) (ServerList.params list)) list )

    else
        ( status, cmd, { state = list, cmd = Cmd.none, requests = [], save = Nothing } )


writeAddress : Model -> Maybe String -> Cmd Msg
writeAddress model address =
    Maybe.map (Nav.replaceUrl model.key) address |> Maybe.withDefault Cmd.none



-- SUBSCRIPTIONS


subscriptions : Model -> Sub Msg
subscriptions _ =
    Time.every 30000 Tick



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

            ( Remote.Loaded user, _, _ ) ->
                [ Klar.stylesheetFor model.settings, appFrame model user ]

            _ ->
                [ Klar.stylesheetFor model.settings, signInView model ]
    }


signInView : Model -> Html Msg
signInView model =
    PageSignIn.view
        { context = context model
        , failure = model.signInFailure
        , email = model.email
        , password = model.password
        , busy = Remote.isLoading model.session
        , demoUsers = model.demoUsers
        , onEmail = EmailChanged
        , onPassword = PasswordMsg
        , onSubmit = SubmitSignIn
        , onPick = PickDemoUser
        }


pageName : Model -> String
pageName model =
    let
        locale =
            Settings.locale model.settings
    in
    case model.route of
        Route.Dashboard ->
            Copy.dashboard locale

        Route.Orders ->
            Copy.orders locale

        Route.OrderShow _ ->
            Copy.orders locale

        Route.DeliveryNote _ ->
            Copy.orders locale

        Route.Vehicles ->
            Copy.vehicles locale

        Route.Settings ->
            Copy.settingsTitle locale

        Route.NotFound ->
            Copy.notFoundTitle locale


{-| The user menu of a demo server: the other demo users, one click each (COMMON 1.5).
-}
demoMenu : Model -> User -> Html Msg
demoMenu model user =
    let
        locale =
            model.settings |> Settings.locale

        others =
            Remote.toMaybe model.demoUsers |> Maybe.withDefault [] |> List.filter (\demo -> demo.email /= user.email)
    in
    Menu.view UserMenuMsg
        [ Menu.kebab (Copy.switchDemoUser locale)
        , Menu.alignEnd
        , Menu.settings model.settings
        , Menu.items (Menu.heading (Copy.switchDemoUser locale) :: List.map (\demo -> Menu.item (demo.name ++ " · " ++ Copy.role locale demo.role) (SwitchDemo demo.email)) others)
        ]
        model.userMenu


appFrame : Model -> User -> Html Msg
appFrame model user =
    let
        ctx =
            context model

        menu =
            if user.demo && Remote.toMaybe model.demoUsers /= Just [] then
                [ AppShell.userMenu (demoMenu model user) ]

            else
                []
    in
    AppShell.view
        ([ AppShell.state ShellMsg model.shell
         , AppShell.settings model.settings
         , AppShell.brand (AppShell.brandLink { name = Copy.appName ctx.locale, href = Route.toPath Route.Dashboard, logo = Just (Icon.sized Icon.Large Icon.truck) })
         , AppShell.userName user.name
         , AppShell.userRole (Copy.role ctx.locale user.role)
         , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation ctx model.session), SideNav.settings model.settings ] model.shell)
         , AppShell.pageTitle (pageName model)
         , AppShell.banner (Text.caption (Copy.demoSynthetic ctx.locale))
         , AppShell.contentMaxWidth 1600
         , AppShell.overlays (orderOverlays model ctx)
         , AppShell.actions
            [ Button.view [ Button.ghost, Button.small, Button.icon Icon.logOut, Button.onClick RequestSignOut, Button.settings model.settings ] (Copy.signOut ctx.locale)
            ]
         ]
            ++ menu
        )
        [ pageView model user ]


orderOverlays : Model -> Context -> List (Overlay.Overlay Msg)
orderOverlays model ctx =
    case ( model.route, model.order ) of
        ( Route.OrderShow _, Just page ) ->
            List.map (Overlay.map OrderMsg) (PageOrder.overlays ctx page)

        _ ->
            []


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
    in
    case model.route of
        Route.Dashboard ->
            only staff (PageDashboard.view { context = ctx, userName = user.name, tiles = model.tiles, onReload = Reload })

        Route.Orders ->
            PageOrders.view
                { context = ctx
                , orders = model.orders
                , status = model.ordersStatus
                , window = model.ordersWindow
                , toMsg = OrdersMsg
                , statusMsg = OrdersStatus
                , onAllDates = AllDates
                , onQuick = QuickFilter
                , onReload = Reload
                }

        Route.OrderShow _ ->
            case model.order of
                Just page ->
                    PageOrder.view ctx user.permissions page |> Html.map OrderMsg

                Nothing ->
                    PageNotFound.view ctx

        Route.DeliveryNote _ ->
            PageNotFound.view ctx

        Route.Vehicles ->
            only staff
                (PageVehicles.view
                    { context = ctx
                    , vehicles = model.vehicles
                    , status = model.vehiclesStatus
                    , toMsg = VehiclesMsg
                    , statusMsg = VehiclesStatus
                    , onReload = Reload
                    }
                )

        Route.Settings ->
            PageSettings.view { context = ctx, setLocale = SetLocale, setMode = SetMode, setDensity = SetDensity }

        Route.NotFound ->
            PageNotFound.view ctx
