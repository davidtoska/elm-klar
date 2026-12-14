port module Main exposing (main)

import Api exposing (DemoUser, Failure, Hit, Order, Paged, Tiles, User, Vehicle)
import Browser
import Browser.Navigation as Nav
import Copy exposing (Key(..))
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Card as Card
import Klar.CommandPalette as CommandPalette
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Audit as Audit
import Page.Driver as Driver
import Page.Drivers as Drivers
import Page.Exceptions as Exceptions
import Page.Order as OrderPage
import Page.OrderForm as OrderForm
import Page.RouteBoard as RouteBoard
import Page.RouteDetail as RouteDetail
import Page.Vehicle as VehiclePage
import Page.VehicleForm as VehicleForm
import Route exposing (Route)
import Task
import Time
import Ui
import Url exposing (Url)


port savePreferences : String -> Cmd msg



-- MODEL


{-| A server list: its table (query, selection), the last answer and the ticket of the
request that may still answer. A reply with another ticket is ignored.
-}
type alias ListState a =
    { table : Table.State Int
    , data : Remote (Paged a)
    , ticket : Int
    , status : Select.State String
    }


{-| The page of the current route that keeps state of its own. The two lists
(orders, vehicles) are in the model because they keep their query when the user returns.
-}
type Page
    = Blank
    | OrderDetailPage OrderPage.Model
    | OrderFormPage OrderForm.Model
    | RouteDetailPage RouteDetail.Model
    | VehicleDetailPage VehiclePage.Model
    | VehicleFormPage VehicleForm.Model
    | DriversPage Drivers.Model
    | DriverDetailPage Driver.Model
    | RouteBoardPage RouteBoard.Model
    | ExceptionsPage Exceptions.Model
    | AuditPage Audit.Model


type alias Model =
    { key : Nav.Key
    , seed : String
    , counter : Int
    , page : Page
    , route : Route
    , shell : AppShell.State String
    , settings : Settings.Settings
    , session : Remote User
    , email : String
    , password : PasswordInput.State
    , signInFailure : Maybe Failure
    , demoUsers : Remote (List DemoUser)
    , tiles : Remote Tiles
    , orders : ListState Order
    , vehicles : ListState Vehicle
    , palette : CommandPalette.State
    , shortcuts : Shortcut.State
    , hits : Remote (List Hit)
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
    | SignedOut (Result Failure ())
    | GotTiles (Result Failure Tiles)
    | OrdersTable Table.Msg
    | OrdersStatus (Select.Msg String)
    | GotOrders Int (Result Failure (Paged Order))
    | VehiclesTable Table.Msg
    | VehiclesStatus (Select.Msg String)
    | GotVehicles Int (Result Failure (Paged Vehicle))
    | OpenOrder Int
    | OpenVehicle Int
    | OrderMsg OrderPage.Msg
    | OrderFormMsg OrderForm.Msg
    | RouteMsg RouteDetail.Msg
    | VehicleMsg VehiclePage.Msg
    | VehicleFormMsg VehicleForm.Msg
    | DriversMsg Drivers.Msg
    | DriverMsg Driver.Msg
    | BoardMsg RouteBoard.Msg
    | ExceptionsMsg Exceptions.Msg
    | AuditMsg Audit.Msg
    | PaletteMsg CommandPalette.Msg
    | ShortcutMsg Shortcut.Msg
    | OpenPalette
    | GotHits String (Result Failure (List Hit))
    | RetryHits
    | GoTo String
    | Reload
    | SetLocale Locale.Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density
    | GotZone Time.Zone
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
      , seed = D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "s"
      , counter = 0
      , page = Blank
      , route = route
      , shell = AppShell.init { id = "fleet-shell", key = key, url = url }
      , settings = savedSettings flags
      , session = Remote.Loading
      , email = ""
      , password = PasswordInput.init "sign-in-password"
      , signInFailure = Nothing
      , demoUsers = Remote.Loading
      , tiles = Remote.NotAsked
      , orders = initList "orders"
      , vehicles = initList "vehicles"
      , palette = CommandPalette.init "fleet-palette"
      , shortcuts = Shortcut.init
      , hits = Remote.NotAsked
      }
    , Cmd.batch
        [ Api.get "/api/session" Api.userDecoder GotSession
        , Api.get "/api/demo-users" Api.demoUsersDecoder GotDemoUsers
        , Task.perform GotZone Time.here
        , Task.perform Tick Time.now
        ]
    )


initList : String -> ListState a
initList name =
    { table = Table.init (name ++ "-table")
    , data = Remote.NotAsked
    , ticket = 0
    , status = Select.init (name ++ "-status")
    }



-- PREFERENCES


{-| The flags are what `encodePreferences` wrote (and a `seed`); the decoder never fails.
-}
savedSettings : D.Value -> Settings.Settings
savedSettings flags =
    let
        base =
            Settings.default |> Settings.withTheme Theme.ocean
    in
    D.decodeValue (Settings.preferencesDecoder base) flags |> Result.withDefault base


remember : Model -> ( Model, Cmd Msg )
remember model =
    ( model, savePreferences (E.encode 0 (Settings.encodePreferences model.settings)) )


t : Model -> Key -> String
t model =
    Copy.text (Settings.locale model.settings)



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
                            enter { model | route = route, shell = AppShell.setPage (navigation model) (Route.key route) shell }
                    in
                    ( entered, Cmd.batch [ Cmd.map ShellMsg cmd, load ] )

        GotSession (Ok user) ->
            signedIn user model

        GotSession (Err failure) ->
            ( { model | session = Remote.Failed (Api.failureProblem failure) }, Cmd.none )

        GotDemoUsers result ->
            ( { model | demoUsers = Remote.settle model.demoUsers (Result.mapError Api.failureProblem result) }, Cmd.none )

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

        SignedOut _ ->
            ( { model
                | session = Remote.NotAsked
                , tiles = Remote.NotAsked
                , orders = initList "orders"
                , vehicles = initList "vehicles"
                , page = Blank
                , signInFailure = Nothing
              }
            , Cmd.none
            )

        GotTiles result ->
            ( { model | tiles = Remote.settle model.tiles (Result.mapError Api.failureProblem result) }
                |> expireOn result
            , Cmd.none
            )

        OrdersTable inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.orders.table

                changed =
                    Table.query table /= Table.query model.orders.table

                orders =
                    model.orders

                next =
                    { model | orders = { orders | table = table } }

                ( loaded, load ) =
                    if changed then
                        loadOrders next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map OrdersTable cmd, load ] )

        OrdersStatus inner ->
            let
                ( status, cmd ) =
                    Select.update inner model.orders.status

                orders =
                    model.orders

                next =
                    { model | orders = { orders | status = status, table = Table.setPage 1 orders.table } }

                ( loaded, load ) =
                    if Select.value status /= Select.value orders.status then
                        loadOrders next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map OrdersStatus cmd, load ] )

        GotOrders ticket result ->
            if ticket /= model.orders.ticket then
                ( model, Cmd.none )

            else
                let
                    orders =
                        model.orders
                in
                ( { model | orders = { orders | data = Remote.settle orders.data (Result.mapError Api.failureProblem result) } }
                    |> expireOn result
                , Cmd.none
                )

        VehiclesTable inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.vehicles.table

                changed =
                    Table.query table /= Table.query model.vehicles.table

                vehicles =
                    model.vehicles

                next =
                    { model | vehicles = { vehicles | table = table } }

                ( loaded, load ) =
                    if changed then
                        loadVehicles next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map VehiclesTable cmd, load ] )

        VehiclesStatus inner ->
            let
                ( status, cmd ) =
                    Select.update inner model.vehicles.status

                vehicles =
                    model.vehicles

                next =
                    { model | vehicles = { vehicles | status = status, table = Table.setPage 1 vehicles.table } }

                ( loaded, load ) =
                    if Select.value status /= Select.value vehicles.status then
                        loadVehicles next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map VehiclesStatus cmd, load ] )

        GotVehicles ticket result ->
            if ticket /= model.vehicles.ticket then
                ( model, Cmd.none )

            else
                let
                    vehicles =
                        model.vehicles
                in
                ( { model | vehicles = { vehicles | data = Remote.settle vehicles.data (Result.mapError Api.failureProblem result) } }
                    |> expireOn result
                , Cmd.none
                )

        OpenOrder id ->
            ( model, Nav.pushUrl model.key (Route.toPath (Route.OrderShow id)) )

        OpenVehicle id ->
            ( model, Nav.pushUrl model.key (Route.toPath (Route.VehicleShow id)) )

        OrderMsg inner ->
            case model.page of
                OrderDetailPage page ->
                    pageStep OrderDetailPage OrderMsg (OrderPage.failure inner) (OrderPage.update inner page) model

                _ ->
                    ( model, Cmd.none )

        OrderFormMsg inner ->
            case ( model.page, Remote.toMaybe model.session ) of
                ( OrderFormPage page, Just user ) ->
                    pageStep OrderFormPage OrderFormMsg (OrderForm.failure inner) (OrderForm.update (context model user) inner page) model

                _ ->
                    ( model, Cmd.none )

        RouteMsg inner ->
            case ( model.page, Remote.toMaybe model.session ) of
                ( RouteDetailPage page, Just user ) ->
                    pageStep RouteDetailPage RouteMsg (RouteDetail.failure inner) (RouteDetail.update (context model user) inner page) model

                _ ->
                    ( model, Cmd.none )

        VehicleMsg inner ->
            case ( model.page, Remote.toMaybe model.session ) of
                ( VehicleDetailPage page, Just user ) ->
                    pageStep VehicleDetailPage VehicleMsg (VehiclePage.failure inner) (VehiclePage.update (context model user) inner page) model

                _ ->
                    ( model, Cmd.none )

        VehicleFormMsg inner ->
            case ( model.page, Remote.toMaybe model.session ) of
                ( VehicleFormPage page, Just user ) ->
                    pageStep VehicleFormPage VehicleFormMsg (VehicleForm.failure inner) (VehicleForm.update (context model user) inner page) model

                _ ->
                    ( model, Cmd.none )

        DriversMsg inner ->
            case ( model.page, Remote.toMaybe model.session ) of
                ( DriversPage page, Just user ) ->
                    pageStep DriversPage DriversMsg (Drivers.failure inner) (Drivers.update (context model user) inner page) model

                _ ->
                    ( model, Cmd.none )

        DriverMsg inner ->
            case ( model.page, Remote.toMaybe model.session ) of
                ( DriverDetailPage page, Just user ) ->
                    pageStep DriverDetailPage DriverMsg (Driver.failure inner) (Driver.update (context model user) inner page) model

                _ ->
                    ( model, Cmd.none )

        BoardMsg inner ->
            case ( model.page, Remote.toMaybe model.session ) of
                ( RouteBoardPage page, Just user ) ->
                    pageStep RouteBoardPage BoardMsg (RouteBoard.failure inner) (RouteBoard.update (context model user) inner page) model

                _ ->
                    ( model, Cmd.none )

        ExceptionsMsg inner ->
            case ( model.page, Remote.toMaybe model.session ) of
                ( ExceptionsPage page, Just user ) ->
                    pageStep ExceptionsPage ExceptionsMsg (Exceptions.failure inner) (Exceptions.update (context model user) inner page) model

                _ ->
                    ( model, Cmd.none )

        AuditMsg inner ->
            case ( model.page, Remote.toMaybe model.session ) of
                ( AuditPage page, Just user ) ->
                    pageStep AuditPage AuditMsg (Audit.failure inner) (Audit.update (context model user) inner page) model

                _ ->
                    ( model, Cmd.none )

        ShortcutMsg inner ->
            let
                ( state, fired ) =
                    Shortcut.update (shortcuts model) inner model.shortcuts

                next =
                    { model | shortcuts = state }
            in
            case fired of
                Just fired_ ->
                    update fired_ next

                Nothing ->
                    ( next, Cmd.none )

        OpenPalette ->
            if isStaff model then
                let
                    ( palette, cmd ) =
                        CommandPalette.open "palette-opener" model.palette
                in
                ( { model | palette = palette, hits = Remote.NotAsked }, Cmd.map PaletteMsg cmd )

            else
                ( model, Cmd.none )

        PaletteMsg inner ->
            let
                ( palette, cmd ) =
                    CommandPalette.update inner model.palette

                text =
                    CommandPalette.query palette

                next =
                    { model | palette = palette }
            in
            if text /= CommandPalette.query model.palette then
                if String.length text < 2 then
                    ( { next | hits = Remote.NotAsked }, Cmd.map PaletteMsg cmd )

                else
                    ( { next | hits = Remote.Loading }
                    , Cmd.batch [ Cmd.map PaletteMsg cmd, searchHits text ]
                    )

            else
                ( next, Cmd.map PaletteMsg cmd )

        GotHits asked result ->
            if asked == CommandPalette.query model.palette then
                ( { model | hits = Remote.settle model.hits (Result.mapError Api.failureProblem result) }
                    |> expireOn result
                , Cmd.none
                )

            else
                ( model, Cmd.none )

        RetryHits ->
            ( { model | hits = Remote.Loading }, searchHits (CommandPalette.query model.palette) )

        GoTo path ->
            ( model, Nav.pushUrl model.key path )

        Reload ->
            enter model

        SetLocale locale ->
            remember { model | settings = Settings.withLocale locale model.settings }

        SetMode mode ->
            remember { model | settings = Settings.withMode mode model.settings }

        SetDensity density ->
            remember { model | settings = Settings.withDensity density model.settings }

        GotZone zone ->
            ( { model | settings = Settings.withZone zone model.settings }, Cmd.none )

        Tick now ->
            ( { model | settings = Settings.withNow now model.settings }, Cmd.none )


{-| What a page gets on every message. The key is new for every message, so a write
started by this message has an Idempotency-Key of its own.
-}
context : Model -> User -> Ui.Ctx
context model user =
    { settings = model.settings
    , navKey = model.key
    , key = model.seed ++ "-" ++ String.fromInt model.counter
    , user = user
    }


pageStep : (a -> Page) -> (b -> Msg) -> Maybe Failure -> ( a, Cmd b ) -> Model -> ( Model, Cmd Msg )
pageStep wrap toMsg failure ( inner, cmd ) model =
    ( expireFailure failure { model | page = wrap inner, counter = model.counter + 1 }, Cmd.map toMsg cmd )


{-| A 401 from any request ends the session in the client too.
-}
expireOn : Result Failure a -> Model -> Model
expireOn result model =
    case result of
        Err failure ->
            expireFailure (Just failure) model

        Ok _ ->
            model


expireFailure : Maybe Failure -> Model -> Model
expireFailure maybe model =
    case maybe of
        Just failure ->
            if failure.status == 401 then
                { model | session = Remote.Failed (Api.failureProblem failure), signInFailure = Just failure }

            else
                model

        Nothing ->
            model


signedIn : User -> Model -> ( Model, Cmd Msg )
signedIn user model =
    let
        home =
            if user.role == "driver" && model.route == Route.Dashboard then
                Route.Orders

            else
                model.route

        next =
            { model | session = Remote.Loaded user, signInFailure = Nothing, route = home }

        ( entered, load ) =
            enter { next | shell = AppShell.setPage (navigation next) (Route.key home) next.shell }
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
                ctx =
                    context model user

                blank =
                    { model | page = Blank, counter = model.counter + 1 }

                staff =
                    user.role /= "driver"

                open wrap toMsg ( page, cmd ) =
                    ( { blank | page = wrap page }, Cmd.map toMsg cmd )
            in
            case model.route of
                Route.Dashboard ->
                    if staff then
                        ( { blank | tiles = Remote.refresh model.tiles }
                        , Api.get "/api/dashboard?days=30" Api.dashboardDecoder GotTiles
                        )

                    else
                        ( blank, Cmd.none )

                Route.Orders ->
                    loadOrders blank

                Route.OrderNew ->
                    if staff then
                        open OrderFormPage OrderFormMsg (OrderForm.init ctx OrderForm.Create)

                    else
                        ( blank, Cmd.none )

                Route.OrderShow id ->
                    open OrderDetailPage OrderMsg (OrderPage.init id)

                Route.OrderEdit id ->
                    if staff then
                        open OrderFormPage OrderFormMsg (OrderForm.init ctx (OrderForm.Edit id))

                    else
                        ( blank, Cmd.none )

                Route.RouteBoard ->
                    if staff then
                        open RouteBoardPage BoardMsg (RouteBoard.init ctx)

                    else
                        ( blank, Cmd.none )

                Route.Exceptions ->
                    if staff then
                        open ExceptionsPage ExceptionsMsg Exceptions.init

                    else
                        ( blank, Cmd.none )

                Route.Audit ->
                    if user.role == "manager" then
                        open AuditPage AuditMsg Audit.init

                    else
                        ( blank, Cmd.none )

                Route.RouteShow id ->
                    open RouteDetailPage RouteMsg (RouteDetail.init id)

                Route.Vehicles ->
                    if staff then
                        loadVehicles blank

                    else
                        ( blank, Cmd.none )

                Route.VehicleNew ->
                    if staff then
                        open VehicleFormPage VehicleFormMsg (VehicleForm.init VehicleForm.Create)

                    else
                        ( blank, Cmd.none )

                Route.VehicleShow id ->
                    if staff then
                        open VehicleDetailPage VehicleMsg (VehiclePage.init id)

                    else
                        ( blank, Cmd.none )

                Route.VehicleEdit id ->
                    if staff then
                        open VehicleFormPage VehicleFormMsg (VehicleForm.init (VehicleForm.Edit id))

                    else
                        ( blank, Cmd.none )

                Route.Drivers ->
                    if staff then
                        open DriversPage DriversMsg Drivers.init

                    else
                        ( blank, Cmd.none )

                Route.DriverShow id ->
                    if staff then
                        open DriverDetailPage DriverMsg (Driver.init id)

                    else
                        ( blank, Cmd.none )

                Route.Settings ->
                    ( blank, Cmd.none )

                Route.NotFound ->
                    ( blank, Cmd.none )


statusFilter : Select.State String -> List ( String, String )
statusFilter select =
    case Select.value select of
        Just value ->
            [ ( "status", value ) ]

        Nothing ->
            []


apiQuery : String -> Select.State String -> Table.State Int -> Api.Query
apiQuery defaultSort select table =
    let
        query =
            Table.query table

        ( sort, descending ) =
            case query.sort of
                ( column, direction ) :: _ ->
                    ( Table.columnName column, direction == Table.Descending )

                [] ->
                    ( defaultSort, False )
    in
    { page = query.page
    , size = query.pageSize
    , sort = sort
    , descending = descending
    , search = query.search
    , filters = statusFilter select
    }


loadOrders : Model -> ( Model, Cmd Msg )
loadOrders model =
    let
        list =
            model.orders

        ticket =
            list.ticket + 1
    in
    ( { model | orders = { list | ticket = ticket, data = Remote.refresh list.data } }
    , Api.get (Api.listPath "orders" (apiQuery "window" list.status list.table)) (Api.pagedDecoder Api.orderDecoder) (GotOrders ticket)
    )


loadVehicles : Model -> ( Model, Cmd Msg )
loadVehicles model =
    let
        list =
            model.vehicles

        ticket =
            list.ticket + 1
    in
    ( { model | vehicles = { list | ticket = ticket, data = Remote.refresh list.data } }
    , Api.get (Api.listPath "vehicles" (apiQuery "plate" list.status list.table)) (Api.pagedDecoder Api.vehicleDecoder) (GotVehicles ticket)
    )



-- PALETTE AND SHORTCUTS


isStaff : Model -> Bool
isStaff model =
    case Remote.toMaybe model.session of
        Just user ->
            user.role /= "driver"

        Nothing ->
            False


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Time.every 30000 Tick
        , Shortcut.subscription ShortcutMsg (shortcuts model) model.shortcuts
        ]


shortcuts : Model -> List (Shortcut.Shortcut Msg)
shortcuts model =
    if isStaff model then
        [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (t model PaletteGroup) (t model PaletteOpen) OpenPalette
            |> Shortcut.inInputs
        ]

    else
        []


searchHits : String -> Cmd Msg
searchHits text =
    Api.get ("/api/search?q=" ++ Url.percentEncode text) Api.hitsDecoder (GotHits text)


hitPath : Hit -> String
hitPath hit =
    case hit.kind of
        "order" ->
            Route.toPath (Route.OrderShow hit.id)

        "vehicle" ->
            Route.toPath (Route.VehicleShow hit.id)

        "driver" ->
            Route.toPath (Route.DriverShow hit.id)

        _ ->
            Route.toPath (Route.RouteShow hit.id)


hitKindText : Model -> Hit -> String
hitKindText model hit =
    case hit.kind of
        "order" ->
            Locale.pick (Settings.locale model.settings) { nb = "Ordre", en = "Order" }

        "vehicle" ->
            t model VehicleLabel

        "driver" ->
            t model DriverLabel

        _ ->
            t model RouteHitKind


paletteOverlay : Model -> Overlay.Overlay Msg
paletteOverlay model =
    let
        page route label icon =
            CommandPalette.item label (GoTo (Route.toPath route))
                |> CommandPalette.withIcon icon
                |> CommandPalette.withDescription (t model PaletteGoTo)

        admin =
            if (Remote.toMaybe model.session |> Maybe.map .role) == Just "manager" then
                [ page Route.Audit (t model AuditTitle) Icon.history ]

            else
                []

        recordItem hit =
            CommandPalette.item hit.title (GoTo (hitPath hit))
                |> CommandPalette.withDescription (hitKindText model hit ++ " · " ++ hit.hint)
                |> CommandPalette.withId (hit.kind ++ "-" ++ String.fromInt hit.id)
    in
    CommandPalette.view PaletteMsg
        [ CommandPalette.sections
            [ CommandPalette.section (t model PaletteGroup)
                ([ page Route.Dashboard (t model Dashboard) Icon.home
                 , page Route.Orders (t model Orders) Icon.package
                 , page Route.RouteBoard (t model RouteBoardTitle) Icon.columns
                 , page Route.Exceptions (t model ExceptionsQueue) Icon.alertOctagon
                 , page Route.Vehicles (t model Vehicles) Icon.truck
                 , page Route.Drivers (t model Drivers) Icon.user
                 ]
                    ++ admin
                    ++ [ page Route.Settings (t model SettingsTitle) Icon.settings ]
                )
            , CommandPalette.remote (t model PaletteRecords) (Remote.map (List.map recordItem) model.hits)
                |> CommandPalette.onRetry RetryHits
                |> CommandPalette.withEmptyText (t model PaletteNothing)
            ]
        , CommandPalette.placeholder (t model PalettePlaceholder)
        , CommandPalette.ariaLabel (t model PaletteLabel)
        , CommandPalette.emptyText (t model PaletteNothing)
        , CommandPalette.settings model.settings
        ]
        model.palette


pageOverlays : Model -> User -> List (Overlay.Overlay Msg)
pageOverlays model user =
    case model.page of
        ExceptionsPage inner ->
            List.map (Overlay.map ExceptionsMsg) (Exceptions.overlays (context model user) inner)

        _ ->
            []



-- NAVIGATION


navigation : Model -> List (SideNav.Entry String Msg)
navigation model =
    let
        role =
            Remote.toMaybe model.session |> Maybe.map .role |> Maybe.withDefault ""

        item route label icon =
            SideNav.item Ids.string { key = Route.key route, label = label, href = Route.toPath route }
                |> SideNav.withIcon icon
    in
    if role == "driver" then
        [ SideNav.section (t model Operations) [ item Route.Orders (t model Orders) Icon.package ]
        , SideNav.section (t model Administration) [ item Route.Settings (t model SettingsTitle) Icon.settings ]
        ]

    else
        [ SideNav.section (t model Operations)
            ([ item Route.Dashboard (t model Dashboard) Icon.home
             , item Route.Orders (t model Orders) Icon.package
             , item Route.RouteBoard (t model RouteBoardTitle) Icon.columns
             , item Route.Exceptions (t model ExceptionsQueue) Icon.alertOctagon
             , item Route.Vehicles (t model Vehicles) Icon.truck
             , item Route.Drivers (t model Drivers) Icon.user
             ]
                ++ (if role == "manager" then
                        [ item Route.Audit (t model AuditTitle) Icon.history ]

                    else
                        []
                   )
            )
        , SideNav.section (t model Administration) [ item Route.Settings (t model SettingsTitle) Icon.settings ]
        ]



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title = pageName model ++ " · Fleet"
    , body =
        [ Klar.stylesheetFor model.settings
        , case model.session of
            Remote.Loaded user ->
                appFrame model user

            Remote.Kept _ ->
                signInView model

            _ ->
                signInView model
        ]
    }


pageName : Model -> String
pageName model =
    case model.route of
        Route.Dashboard ->
            t model Dashboard

        Route.Orders ->
            t model Orders

        Route.OrderNew ->
            t model NewOrder

        Route.OrderShow _ ->
            t model OrderTitle

        Route.OrderEdit _ ->
            t model EditOrder

        Route.RouteBoard ->
            t model RouteBoardTitle

        Route.RouteShow _ ->
            t model RouteTitle

        Route.Exceptions ->
            t model ExceptionsQueue

        Route.Audit ->
            t model AuditTitle

        Route.Vehicles ->
            t model Vehicles

        Route.VehicleNew ->
            t model NewVehicle

        Route.VehicleShow _ ->
            t model VehicleTitle

        Route.VehicleEdit _ ->
            t model EditVehicle

        Route.Drivers ->
            t model Drivers

        Route.DriverShow _ ->
            t model DriverTitle

        Route.Settings ->
            t model SettingsTitle

        Route.NotFound ->
            t model NotFoundTitle


appFrame : Model -> User -> Html Msg
appFrame model user =
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand (AppShell.brandLink { name = t model AppName, href = Route.toPath Route.Dashboard, logo = Just (Icon.sized Icon.Large Icon.truck) })
        , AppShell.userName user.name
        , AppShell.userRole (Copy.role (Settings.locale model.settings) user.role)
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model), SideNav.settings model.settings ] model.shell)
        , AppShell.pageTitle (pageName model)
        , AppShell.banner (Text.caption (t model DemoSynthetic))
        , AppShell.contentMaxWidth 1600
        , AppShell.shortcuts (Shortcut.listen ShortcutMsg (shortcuts model) model.shortcuts)
        , AppShell.actions
            [ Button.view [ Button.ghost, Button.small, Button.icon Icon.search, Button.id "palette-opener", Button.onClick OpenPalette, Button.settings model.settings ] (t model PaletteLabel)
            , Button.view [ Button.ghost, Button.small, Button.icon Icon.logOut, Button.onClick RequestSignOut, Button.settings model.settings ] (t model SignOut)
            ]
        , AppShell.overlays (paletteOverlay model :: pageOverlays model user)
        ]
        [ pageView model user ]


pageView : Model -> User -> Html Msg
pageView model user =
    let
        ctx =
            context model user

        staff =
            user.role /= "driver"

        only allowed body =
            if allowed then
                body

            else
                restricted model
    in
    case ( model.route, model.page ) of
        ( Route.Dashboard, _ ) ->
            only staff (dashboardView model user)

        ( Route.Orders, _ ) ->
            ordersView model user

        ( Route.OrderNew, OrderFormPage inner ) ->
            only staff (Html.map OrderFormMsg (OrderForm.view ctx inner))

        ( Route.OrderEdit _, OrderFormPage inner ) ->
            only staff (Html.map OrderFormMsg (OrderForm.view ctx inner))

        ( Route.OrderShow _, OrderDetailPage inner ) ->
            Html.map OrderMsg (OrderPage.view ctx inner)

        ( Route.RouteBoard, RouteBoardPage inner ) ->
            only staff (Html.map BoardMsg (RouteBoard.view ctx inner))

        ( Route.Exceptions, ExceptionsPage inner ) ->
            only staff (Html.map ExceptionsMsg (Exceptions.view ctx inner))

        ( Route.Audit, AuditPage inner ) ->
            only (user.role == "manager") (Html.map AuditMsg (Audit.view ctx inner))

        ( Route.RouteShow _, RouteDetailPage inner ) ->
            Html.map RouteMsg (RouteDetail.view ctx inner)

        ( Route.Vehicles, _ ) ->
            only staff (vehiclesView model user)

        ( Route.VehicleNew, VehicleFormPage inner ) ->
            only staff (Html.map VehicleFormMsg (VehicleForm.view ctx inner))

        ( Route.VehicleEdit _, VehicleFormPage inner ) ->
            only staff (Html.map VehicleFormMsg (VehicleForm.view ctx inner))

        ( Route.VehicleShow _, VehicleDetailPage inner ) ->
            only staff (Html.map VehicleMsg (VehiclePage.view ctx inner))

        ( Route.Drivers, DriversPage inner ) ->
            only staff (Html.map DriversMsg (Drivers.view ctx inner))

        ( Route.DriverShow _, DriverDetailPage inner ) ->
            only staff (Html.map DriverMsg (Driver.view ctx inner))

        ( Route.Settings, _ ) ->
            settingsView model

        ( Route.NotFound, _ ) ->
            Layout.stack [ Layout.gap 4 ]
                [ PageHeader.view [ PageHeader.title (t model NotFoundTitle) ]
                , EmptyState.view [ EmptyState.title (t model NotFoundTitle), EmptyState.description (t model NotFoundBody), EmptyState.settings model.settings ]
                ]

        _ ->
            restricted model


restricted : Model -> Html Msg
restricted model =
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (pageName model) ]
        , Alert.view [ Alert.tone Theme.Warning, Alert.settings model.settings ] (t model OnlyForRole)
        ]


signInView : Model -> Html Msg
signInView model =
    let
        problem field =
            model.signInFailure |> Maybe.andThen (\failure -> Dict.get field failure.fields)

        generalProblem =
            case model.signInFailure of
                Just failure ->
                    if Dict.isEmpty failure.fields then
                        Just
                            (if failure.status == 401 && failure.code == "badCredentials" then
                                t model WrongCredentials

                             else if failure.status == 401 then
                                t model SessionExpired

                             else
                                failure.message
                            )

                    else
                        Nothing

                Nothing ->
                    Nothing
    in
    Settings.scope model.settings
        [ Layout.container [ Layout.maxWidth 720, Layout.padding 10 ]
            [ Layout.stack [ Layout.gap 6 ]
                [ Layout.row [ Layout.gap 3, Layout.alignCenter ] [ Icon.sized Icon.Huge Icon.truck, Text.title (t model AppName) ]
                , Text.lead (t model SignInIntro)
                , Card.view [ Card.title (t model SignInTitle), Card.subtitle (t model DemoSynthetic) ]
                    [ Layout.stack [ Layout.gap 4 ]
                        [ case generalProblem of
                            Just message ->
                                Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.settings model.settings ] message

                            Nothing ->
                                Html.text ""
                        , TextInput.view
                            [ TextInput.id "sign-in-email"
                            , TextInput.label (t model Email)
                            , TextInput.email
                            , TextInput.value model.email
                            , TextInput.onInput EmailChanged
                            , TextInput.autocomplete "username"
                            , TextInput.errorMaybe (problem "email")
                            , TextInput.settings model.settings
                            ]
                        , PasswordInput.view PasswordMsg
                            [ PasswordInput.label (t model Password)
                            , PasswordInput.currentPassword
                            , PasswordInput.onEnter SubmitSignIn
                            , PasswordInput.errorMaybe (problem "password")
                            , PasswordInput.settings model.settings
                            ]
                            model.password
                        , Button.view [ Button.primary, Button.id "sign-in", Button.submit, Button.onClick SubmitSignIn, Button.loading (Remote.isLoading model.session), Button.settings model.settings ] (t model SignIn)
                        ]
                    ]
                , Card.view [ Card.title (t model DemoUsers), Card.subtitle (t model DemoUsersHint), Card.headingLevel 2 ]
                    (RemoteView.view [ RemoteView.id "demo-users", RemoteView.settings model.settings ]
                        model.demoUsers
                        (\users ->
                            [ Layout.row [ Layout.gap 2, Layout.wrap ]
                                (List.map
                                    (\demo ->
                                        Button.view [ Button.secondary, Button.small, Button.onClick (PickDemoUser demo.email), Button.settings model.settings ]
                                            (demo.name ++ " · " ++ Copy.role (Settings.locale model.settings) demo.role)
                                    )
                                    users
                                )
                            ]
                        )
                    )
                ]
            ]
        ]



-- DASHBOARD


dashboardView : Model -> User -> Html Msg
dashboardView model user =
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t model Dashboard)
            , PageHeader.subtitle (t model (WelcomeBack user.name))
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings model.settings ] (t model Refresh) ]
            ]
        , Layout.stack []
            (RemoteView.view [ RemoteView.id "dashboard-tiles", RemoteView.onRetry Reload, RemoteView.settings model.settings ]
                model.tiles
                (\tiles ->
                    [ Stat.row
                        [ stat model OpenOrders tiles.openOrders
                        , stat model OpenExceptions tiles.openExceptions
                        , stat model RoutesToday tiles.todayRoutes
                        , stat model VehiclesAvailable tiles.vehiclesAvailable
                        , stat model VehiclesInMaintenance tiles.vehiclesInMaintenance
                        , stat model ServiceDueSoon tiles.serviceDueSoon
                        , Stat.view [ Stat.label (t model OnTimeRate), Stat.decimal 1 (tiles.onTimeRate * 100), Stat.unit "%", Stat.settings model.settings ]
                        ]
                    ]
                )
            )
        ]


stat : Model -> Key -> Int -> Html Msg
stat model label value =
    Stat.view [ Stat.label (t model label), Stat.int value, Stat.settings model.settings ]



-- ORDERS


statusOptions : Locale.Locale -> List String -> List (Select.Option String)
statusOptions locale values =
    List.map (\value -> Select.option value (Copy.status locale value)) values


ordersView : Model -> User -> Html Msg
ordersView model user =
    let
        locale =
            Settings.locale model.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (t model Orders)
            , PageHeader.actions
                (Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings model.settings ] (t model Refresh)
                    :: (if user.role == "driver" then
                            []

                        else
                            [ Button.view [ Button.primary, Button.icon Icon.plus, Button.href (Link.internal (Route.toPath Route.OrderNew)), Button.settings model.settings ] (t model NewOrder) ]
                       )
                )
            ]
        , Select.view OrdersStatus
            [ Select.label (t model StatusFilter)
            , Select.placeholder (t model AllStatuses)
            , Select.clearable
            , Select.options (statusOptions locale [ "new", "planned", "dispatched", "delivered", "failed" ])
            , Select.settings model.settings
            ]
            model.orders.status
        , Table.view OrdersTable
            [ Table.rowId Ids.int .id
            , Table.rowLabel .number
            , Table.remote (Remote.map .items model.orders.data)
            , Table.server { total = Remote.toMaybe model.orders.data |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "number") (t model Number) .number [ Table.minWidth 110 ]
                , Table.text (Table.columnId "customer") (t model Customer) .customer [ Table.minWidth 180 ]
                , Table.text (Table.columnId "city") (t model City) .city []
                , Table.text (Table.columnId "depot") (t model Depot) .depotName []
                , Table.text (Table.columnId "window") (t model Window) (\o -> Ui.windowText model.settings o.windowStart o.windowEnd) [ Table.minWidth 190 ]
                , Table.int (Table.columnId "weight") (t model Weight) .weightKg [ Table.alignRight ]
                , Table.badge (Table.columnId "priority") (t model Priority) (\o -> ( Ui.priorityTone o.priority, Copy.priority locale o.priority )) []
                , Table.status (Table.columnId "status") (t model Status) (\o -> ( Ui.orderTone o.status, Copy.status locale o.status )) []
                ]
            , Table.searchable
            , Table.searchPlaceholder (t model SearchOrders)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.onRowClick (\o -> OpenOrder o.id)
            , Table.ariaLabel (t model Orders)
            , Table.settings model.settings
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.emptyState [ EmptyState.title (t model NoOrders), EmptyState.description (t model TryAnotherSearch) ]
            ]
            model.orders.table
        ]



-- VEHICLES


vehiclesView : Model -> User -> Html Msg
vehiclesView model user =
    let
        locale =
            Settings.locale model.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (t model Vehicles)
            , PageHeader.actions
                (Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings model.settings ] (t model Refresh)
                    :: (if user.role == "manager" then
                            [ Button.view [ Button.primary, Button.icon Icon.plus, Button.href (Link.internal (Route.toPath Route.VehicleNew)), Button.settings model.settings ] (t model NewVehicle) ]

                        else
                            []
                       )
                )
            ]
        , Select.view VehiclesStatus
            [ Select.label (t model StatusFilter)
            , Select.placeholder (t model AllStatuses)
            , Select.clearable
            , Select.options (statusOptions locale [ "available", "maintenance", "retired" ])
            , Select.settings model.settings
            ]
            model.vehicles.status
        , Table.view VehiclesTable
            [ Table.rowId Ids.int .id
            , Table.rowLabel .plate
            , Table.remote (Remote.map .items model.vehicles.data)
            , Table.server { total = Remote.toMaybe model.vehicles.data |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "plate") (t model Plate) .plate [ Table.minWidth 120 ]
                , Table.text (Table.columnId "depot") (t model Depot) .depotName []
                , Table.text (Table.columnId "kind") (t model Kind) (\v -> Copy.status locale v.kind) []
                , Table.int (Table.columnId "capacity") (t model Capacity) .capacityKg [ Table.alignRight ]
                , Table.int (Table.columnId "odometer") (t model Odometer) .odometerKm [ Table.alignRight ]
                , Table.text (Table.columnId "service") (t model NextService) .nextServiceOn []
                , Table.status (Table.columnId "status") (t model Status) (\v -> ( Ui.vehicleTone v.status, Copy.status locale v.status )) []
                ]
            , Table.searchable
            , Table.searchPlaceholder (t model SearchVehicles)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.onRowClick (\v -> OpenVehicle v.id)
            , Table.ariaLabel (t model Vehicles)
            , Table.settings model.settings
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.emptyState [ EmptyState.title (t model NoVehicles), EmptyState.description (t model TryAnotherSearch) ]
            ]
            model.vehicles.table
        ]



-- SETTINGS


settingsView : Model -> Html Msg
settingsView model =
    let
        locale =
            Settings.locale model.settings

        choice label pressed msg =
            Button.view [ Button.secondary, Button.pressed pressed, Button.onClick msg, Button.settings model.settings ] label
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (t model SettingsTitle) ]
        , Card.view [ Card.title (t model Language), Card.subtitle (t model LanguageHint), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice "English" (locale == Locale.en) (SetLocale Locale.en)
                , choice "Norsk" (locale == Locale.nb) (SetLocale Locale.nb)
                ]
            ]
        , Card.view [ Card.title (t model ThemeMode), Card.subtitle (t model ThemeModeHint), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (t model Light) (Settings.mode model.settings == Theme.Light) (SetMode Theme.Light)
                , choice (t model Dark) (Settings.mode model.settings == Theme.Dark) (SetMode Theme.Dark)
                , choice "System" (Settings.mode model.settings == Theme.System) (SetMode Theme.System)
                ]
            ]
        , Card.view [ Card.title (t model Density), Card.subtitle (t model DensityHint), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (t model Compact) (Settings.density model.settings == Theme.Compact) (SetDensity Theme.Compact)
                , choice (t model Normal) (Settings.density model.settings == Theme.Normal) (SetDensity Theme.Normal)
                , choice (t model Comfortable) (Settings.density model.settings == Theme.Comfortable) (SetDensity Theme.Comfortable)
                ]
            ]
        ]
