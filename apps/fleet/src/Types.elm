module Types exposing (Model, Msg(..), adminEnv, context, customersEnv, driversEnv, isOfRoute, isOfSession, navigation, paletteEnv, place, routesEnv, seedOf, vehiclesEnv, workOrdersEnv)

{-| The model and the messages of Main, in a module of their own so that `View` can read them.
-}

import AdminScreens
import Api exposing (DemoUser, Order, User)
import Api.Exceptions as ApiExceptions
import Browser
import Browser.Navigation as Nav
import Context exposing (Context)
import CustomerPages
import DriverPages
import DriverScreens
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Klar.Theme as Theme
import Lists
import Live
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
import Route exposing (Route)
import RoutePages
import Time
import VehicleScreens
import WorkOrderScreens


{-| `keys` are those of Main (the preferences and the sign-out); a page gets the seed and `visits`, which
counts the pages that were opened, as the seed of its own. `person` counts the people who have used the page,
`signIns` the sessions (see `Main.update`).
-}
type alias Model =
    { key : Nav.Key
    , route : Route
    , shell : AppShell.State String
    , settings : Settings.Settings
    , browser : Settings.Settings
    , now : Time.Posix
    , userMenu : Menu.State
    , session : Remote User
    , checking : Bool
    , signIn : PageSignIn.Model
    , signInFailure : Maybe Remote.Problem
    , demoUsers : Remote (List DemoUser)
    , dashboard : PageDashboard.Model
    , query : String
    , orders : Lists.Page Order
    , ordersBulk : OrdersBulk.Model
    , vehicles : VehicleScreens.Model
    , maintenance : Maintenance.Model
    , workOrders : WorkOrderScreens.Model
    , reports : ReportScreens.Model
    , admin : AdminScreens.Model
    , imports : PageImport.Model
    , ownSettings : PageSettings.Model
    , preferenceSave : Preferences.Saving
    , depots : Remote (List Api.Depot)
    , customers : CustomerPages.Model
    , drivers : DriverScreens.Model
    , routes : RoutePages.Model
    , exceptions : PageExceptions.Model
    , exceptionCount : Maybe Int
    , from : Route
    , driver : DriverPages.Model
    , seed : String
    , visits : Int
    , keys : KlarApi.Keys
    , person : Int
    , signIns : Int
    , order : Maybe PageOrder.Model
    , orderForm : Maybe PageOrderForm.Model
    , guard : LeaveGuard.Guard () String
    , flash : Maybe String
    , live : Live.Model
    , notices : Notices.Model
    , palette : Palette.Model
    , search : PageSearch.Model
    , lastUser : Maybe Int
    , refusal : Maybe Navigation.Refusal
    , width : Int
    }


type Msg
    = From { person : Int, signIns : Int, route : Route } Msg
    | ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | OrderFormMsg PageOrderForm.Msg
    | GotSession (Result Remote.Problem User)
    | GotDemoUsers (Result Remote.Problem (List DemoUser))
    | SignInMsg PageSignIn.Msg
    | SignedIn (Result Remote.Problem User)
    | RequestSignOut
    | UserMenuMsg Menu.Msg
    | SwitchDemo String
    | Switched (Result Remote.Problem User)
    | SignedOut (KlarApi.Reply ())
    | RefusalRead
    | DashboardMsg PageDashboard.Msg
    | OrdersMsg (Lists.Msg Order)
    | OrdersBulkMsg OrdersBulk.Msg
    | VehiclesMsg VehicleScreens.Msg
    | MaintenanceMsg Maintenance.Msg
    | WorkOrdersMsg WorkOrderScreens.Msg
    | ReportsMsg ReportScreens.Msg
    | AdminMsg AdminScreens.Msg
    | ImportMsg PageImport.Msg
    | SettingsMsg PageSettings.Msg
    | PreferencesSaved (KlarApi.Reply ())
    | GotDepots (Result Remote.Problem (List Api.Depot))
    | CustomersMsg CustomerPages.Msg
    | DriversMsg DriverScreens.Msg
    | RoutesMsg RoutePages.Msg
    | ExceptionsMsg PageExceptions.Msg
    | GotCount (Result Remote.Problem ApiExceptions.Page)
    | DriverMsg DriverPages.Msg
    | OrderMsg PageOrder.Msg
    | PrintNote
    | Go String
    | Reload
    | SetLocale Locale.Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density
    | Tick Time.Posix
    | LiveMsg Live.Msg
    | NoticesMsg Notices.Msg
    | PaletteMsg Palette.Msg
    | SearchMsg PageSearch.Msg
    | GotWidth Int


{-| Whether a message belongs to the page of one route: a record or a form, which every visit opens afresh.
-}
isOfRoute : Msg -> Bool
isOfRoute msg =
    case msg of
        OrderMsg _ ->
            True

        OrderFormMsg _ ->
            True

        WorkOrdersMsg _ ->
            True

        CustomersMsg inner ->
            CustomerPages.isOfRoute inner

        DriversMsg inner ->
            DriverScreens.isOfRoute inner

        VehiclesMsg inner ->
            VehicleScreens.isOfRoute inner

        RoutesMsg inner ->
            RoutePages.isOfRoute inner

        _ ->
            False


{-| Whether a message is about what the person who is signed in sees.
-}
isOfSession : Msg -> Bool
isOfSession msg =
    case msg of
        OrderFormMsg _ ->
            True

        DashboardMsg _ ->
            True

        OrdersMsg _ ->
            True

        OrdersBulkMsg _ ->
            True

        VehiclesMsg _ ->
            True

        MaintenanceMsg _ ->
            True

        WorkOrdersMsg _ ->
            True

        ReportsMsg _ ->
            True

        AdminMsg _ ->
            True

        ImportMsg _ ->
            True

        SettingsMsg _ ->
            True

        GotDepots _ ->
            True

        CustomersMsg _ ->
            True

        DriversMsg _ ->
            True

        RoutesMsg _ ->
            True

        ExceptionsMsg _ ->
            True

        GotCount _ ->
            True

        DriverMsg _ ->
            True

        OrderMsg _ ->
            True

        LiveMsg _ ->
            True

        NoticesMsg _ ->
            True

        PaletteMsg _ ->
            True

        SearchMsg _ ->
            True

        _ ->
            False


context : Model -> Context
context model =
    Context.make model.settings model.now (Remote.toMaybe model.session)


navigation : Context -> Remote User -> Maybe Int -> List (SideNav.Entry String Msg)
navigation ctx session openCount =
    case Remote.toMaybe session of
        Just user ->
            Navigation.entries ctx user openCount

        Nothing ->
            []


{-| What the palette and the keys need: who, where, and whether live updates are paused.
-}
paletteEnv : Model -> User -> Palette.Env
paletteEnv model user =
    { context = context model, user = user, route = model.route, paused = Live.isPaused model.live }


{-| Where a list stands: is its route the open one, and the address query.
-}
place : Model -> Route -> Lists.Place
place model route =
    { onRoute = model.route == route, query = model.query, settings = model.settings, seed = seedOf model }


{-| The seed of the keys of the page that is open.
-}
seedOf : Model -> String
seedOf model =
    model.seed ++ "-" ++ String.fromInt model.visits


{-| What the customer pages need from Main: the seed of the keys and where the list's address stands.
-}
customersEnv : Model -> CustomerPages.Env
customersEnv model =
    { seed = seedOf model, place = place model Route.Customers }


{-| What the driver screens need from Main (as for the customers).
-}
driversEnv : Model -> DriverScreens.Env
driversEnv model =
    { seed = seedOf model, place = place model Route.Drivers, context = context model }


{-| What the vehicle screens need from Main (as for the customers).
-}
vehiclesEnv : Model -> VehicleScreens.Env
vehiclesEnv model =
    { seed = seedOf model, place = place model Route.Vehicles }


{-| What the audit log and the administration screens need from Main (as for the customers).
-}
adminEnv : Model -> AdminScreens.Env
adminEnv model =
    { seed = seedOf model, place = place model Route.Audit }


{-| What the work order screens need from Main.
-}
workOrdersEnv : Model -> WorkOrderScreens.Env
workOrdersEnv model =
    { seed = seedOf model, query = model.query }


{-| What the route pages need from Main. A dispatcher with depots may change only those;
everyone else sees all (the server's rule).
-}
routesEnv : Model -> RoutePages.Env
routesEnv model =
    let
        user =
            Remote.toMaybe model.session

        depotIds =
            case user of
                Just u ->
                    if u.role == "dispatcher" then
                        u.depotIds

                    else
                        []

                Nothing ->
                    []
    in
    { zone = Settings.zone model.settings
    , now = model.now
    , seed = seedOf model
    , place = place model Route.Routes
    , depotIds = depotIds
    , ui = Maybe.map .ui user |> Maybe.withDefault ""
    }
