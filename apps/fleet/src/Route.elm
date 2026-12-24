module Route exposing (Route(..), fromUrl, importId, isImport, key, target, title, toPath)

{-| The addresses of Fleet. Paths, not fragments: the Go server answers every
non-API path with the application page.

After slice F11 (the sequence editor, `/routes/:id/sequence`) the screens are sign-in, dashboard, orders, an order, the order form (new, edit,
duplicate), routes, a route, vehicles and settings, and the print pages of an order's delivery note
and a route's run sheet; the board, exception, audit and driver addresses return with the slices
that own those screens (F23, F25 and later).

-}

import Copy
import Copy.Admin as AdminWords
import Copy.CloseOut as CloseOutWords
import Copy.Customers as CustomerWords
import Copy.Dispatch as Dispatch
import Copy.Driver as Driver
import Copy.Drivers as DriverWords
import Copy.Exceptions as ExceptionWords
import Copy.Import as ImportWords
import Copy.Maintenance as MaintenanceWords
import Copy.Palette as PaletteWords
import Copy.Plan as Plan
import Copy.Reports as ReportWords
import Copy.Routes as Words
import Copy.Schedule as ScheduleWords
import Copy.Vehicles as VehicleWords
import Copy.WorkOrders as WorkOrderWords
import Klar.Locale exposing (Locale)
import Url exposing (Url)
import Url.Builder
import Url.Parser as Parser exposing ((</>), (<?>), Parser)
import Url.Parser.Query as Query


{-| The page's name, in the shell's title and the document title.
-}
title : Locale -> Route -> String
title locale route =
    case route of
        Dashboard ->
            Copy.dashboard locale

        Orders ->
            Copy.orders locale

        OrderShow _ ->
            Copy.orders locale

        OrderNew ->
            Copy.orders locale

        OrderEdit _ ->
            Copy.orders locale

        OrderDuplicate _ ->
            Copy.orders locale

        DeliveryNote _ ->
            Copy.orders locale

        Routes ->
            Words.routes locale

        RouteShow _ ->
            Words.routes locale

        RouteSequence _ ->
            Words.routes locale

        RunSheet _ ->
            Words.routes locale

        Plan _ _ ->
            Plan.word locale "title"

        PlanSheets _ _ ->
            Plan.word locale "title"

        Dispatch _ _ ->
            Dispatch.word locale "title"

        Customers ->
            CustomerWords.word locale "title"

        CustomerShow _ ->
            CustomerWords.word locale "title"

        CustomerNew ->
            CustomerWords.word locale "title"

        CustomerEdit _ ->
            CustomerWords.word locale "title"

        Drivers ->
            DriverWords.word locale "title"

        DriverShow _ ->
            DriverWords.word locale "title"

        DriverNew ->
            DriverWords.word locale "title"

        DriverEdit _ ->
            DriverWords.word locale "title"

        Schedule ->
            ScheduleWords.word locale "title"

        Maintenance ->
            MaintenanceWords.word locale "title"

        ReportOnTime ->
            ReportWords.word locale "onTimeTitle"

        ReportFailures ->
            ReportWords.word locale "failuresTitle"

        ReportUtilisation ->
            ReportWords.word locale "utilisationTitle"

        WorkOrderShow _ ->
            WorkOrderWords.word locale "title"

        WorkOrderNew ->
            WorkOrderWords.word locale "title"

        WorkOrderEdit _ ->
            WorkOrderWords.word locale "title"

        Vehicles ->
            VehicleWords.word locale "title"

        VehicleShow _ ->
            VehicleWords.word locale "title"

        VehicleNew ->
            VehicleWords.word locale "title"

        VehicleEdit _ ->
            VehicleWords.word locale "title"

        Exceptions ->
            ExceptionWords.title locale

        ExceptionShow _ ->
            ExceptionWords.title locale

        MyRoute ->
            Driver.myRoute locale

        MyStop _ ->
            Driver.myRoute locale

        MyCheck ->
            CloseOutWords.word locale "check"

        MyCloseOut ->
            CloseOutWords.word locale "closeOut"

        RouteCloseOut _ ->
            CloseOutWords.word locale "closeOut"

        RouteCheck _ ->
            CloseOutWords.word locale "check"

        OrderImport _ ->
            ImportWords.word locale "title"

        Audit ->
            AdminWords.word locale "auditTitle"

        AdminUsers ->
            AdminWords.word locale "usersTitle"

        AdminRoles ->
            AdminWords.word locale "rolesTitle"

        AdminRules ->
            AdminWords.word locale "rulesTitle"

        Settings ->
            Copy.settingsTitle locale

        Search _ ->
            PaletteWords.word locale "searchTitle"

        NotFound ->
            Copy.notFoundTitle locale


type Route
    = Dashboard
    | Orders
    | OrderShow Int
    | OrderNew
    | OrderEdit Int
    | OrderDuplicate Int
    | DeliveryNote Int
    | Routes
    | RouteShow Int
    | RouteSequence Int
    | RunSheet Int
    | Plan String (Maybe Int)
    | PlanSheets String Int
    | Dispatch String (Maybe Int)
    | Customers
    | CustomerShow Int
    | CustomerNew
    | CustomerEdit Int
    | Drivers
    | DriverShow Int
    | DriverNew
    | DriverEdit Int
    | Schedule
    | Maintenance
    | ReportOnTime
    | ReportFailures
    | ReportUtilisation
    | WorkOrderShow Int
    | WorkOrderNew
    | WorkOrderEdit Int
    | Vehicles
    | VehicleShow Int
    | VehicleNew
    | VehicleEdit Int
    | Exceptions
    | ExceptionShow Int
    | MyRoute
    | MyStop Int
    | MyCheck
    | MyCloseOut
    | RouteCloseOut Int
    | RouteCheck Int
    | OrderImport (Maybe Int)
    | Audit
    | AdminUsers
    | AdminRoles
    | AdminRules
    | Settings
    | Search (Maybe String)
    | NotFound


{-| The leave guard's target: the address a link or the Back button leads to, with its query.
-}
target : Url -> String
target url =
    url.path ++ (Maybe.map ((++) "?") url.query |> Maybe.withDefault "")


fromUrl : Url -> Route
fromUrl url =
    Parser.parse parser url |> Maybe.withDefault NotFound


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Dashboard Parser.top
        , Parser.map Orders (Parser.s "orders")
        , Parser.map OrderNew (Parser.s "orders" </> Parser.s "new")
        , Parser.map OrderEdit (Parser.s "orders" </> Parser.int </> Parser.s "edit")
        , Parser.map OrderDuplicate (Parser.s "orders" </> Parser.int </> Parser.s "duplicate")
        , Parser.map OrderShow (Parser.s "orders" </> Parser.int)
        , Parser.map DeliveryNote (Parser.s "print" </> Parser.s "delivery-note" </> Parser.int)
        , Parser.map Routes (Parser.s "routes")
        , Parser.map RouteShow (Parser.s "routes" </> Parser.int)
        , Parser.map RouteSequence (Parser.s "routes" </> Parser.int </> Parser.s "sequence")
        , Parser.map RunSheet (Parser.s "print" </> Parser.s "run-sheet" </> Parser.int)
        , Parser.map Plan (Parser.s "plan" </> Parser.string <?> Query.int "depot")
        , Parser.map Dispatch (Parser.s "dispatch" </> Parser.string <?> Query.int "depot")
        , Parser.map PlanSheets (Parser.s "print" </> Parser.s "run-sheets" </> Parser.string </> Parser.int)
        , Parser.map Customers (Parser.s "customers")
        , Parser.map CustomerNew (Parser.s "customers" </> Parser.s "new")
        , Parser.map CustomerEdit (Parser.s "customers" </> Parser.int </> Parser.s "edit")
        , Parser.map CustomerShow (Parser.s "customers" </> Parser.int)
        , Parser.map Drivers (Parser.s "drivers")
        , Parser.map DriverNew (Parser.s "drivers" </> Parser.s "new")
        , Parser.map DriverEdit (Parser.s "drivers" </> Parser.int </> Parser.s "edit")
        , Parser.map DriverShow (Parser.s "drivers" </> Parser.int)
        , Parser.map Schedule (Parser.s "schedule")
        , Parser.map Maintenance (Parser.s "maintenance")
        , Parser.map ReportOnTime (Parser.s "reports" </> Parser.s "on-time")
        , Parser.map ReportFailures (Parser.s "reports" </> Parser.s "failures")
        , Parser.map ReportUtilisation (Parser.s "reports" </> Parser.s "utilisation")
        , Parser.map WorkOrderNew (Parser.s "work-orders" </> Parser.s "new")
        , Parser.map WorkOrderEdit (Parser.s "work-orders" </> Parser.int </> Parser.s "edit")
        , Parser.map WorkOrderShow (Parser.s "work-orders" </> Parser.int)
        , Parser.map Vehicles (Parser.s "vehicles")
        , Parser.map VehicleNew (Parser.s "vehicles" </> Parser.s "new")
        , Parser.map VehicleEdit (Parser.s "vehicles" </> Parser.int </> Parser.s "edit")
        , Parser.map VehicleShow (Parser.s "vehicles" </> Parser.int)
        , Parser.map Exceptions (Parser.s "exceptions")
        , Parser.map ExceptionShow (Parser.s "exceptions" </> Parser.int)
        , Parser.map RouteCloseOut (Parser.s "routes" </> Parser.int </> Parser.s "close-out")
        , Parser.map RouteCheck (Parser.s "routes" </> Parser.int </> Parser.s "check")
        , Parser.map MyRoute (Parser.s "my-route")
        , Parser.map MyCheck (Parser.s "my-route" </> Parser.s "check")
        , Parser.map MyCloseOut (Parser.s "my-route" </> Parser.s "close-out")
        , Parser.map MyStop (Parser.s "my-route" </> Parser.s "stops" </> Parser.int)
        , Parser.map (OrderImport Nothing) (Parser.s "orders" </> Parser.s "import")
        , Parser.map (Just >> OrderImport) (Parser.s "orders" </> Parser.s "import" </> Parser.int)
        , Parser.map Audit (Parser.s "audit")
        , Parser.map AdminUsers (Parser.s "admin" </> Parser.s "users")
        , Parser.map AdminRoles (Parser.s "admin" </> Parser.s "roles")
        , Parser.map AdminRules (Parser.s "admin" </> Parser.s "rules")
        , Parser.map Settings (Parser.s "settings")
        , Parser.map Search (Parser.s "search" <?> Query.string "q")
        ]


isImport : Route -> Bool
isImport route =
    case route of
        OrderImport _ ->
            True

        _ ->
            False


{-| The batch of the import page, `Nothing` on its start page.
-}
importId : Route -> Maybe Int
importId route =
    case route of
        OrderImport id ->
            id

        _ ->
            Nothing


toPath : Route -> String
toPath route =
    case route of
        Dashboard ->
            "/"

        Orders ->
            "/orders"

        OrderShow id ->
            "/orders/" ++ String.fromInt id

        OrderNew ->
            "/orders/new"

        OrderEdit id ->
            "/orders/" ++ String.fromInt id ++ "/edit"

        OrderDuplicate id ->
            "/orders/" ++ String.fromInt id ++ "/duplicate"

        DeliveryNote id ->
            "/print/delivery-note/" ++ String.fromInt id

        Routes ->
            "/routes"

        RouteShow id ->
            "/routes/" ++ String.fromInt id

        RouteSequence id ->
            "/routes/" ++ String.fromInt id ++ "/sequence"

        RunSheet id ->
            "/print/run-sheet/" ++ String.fromInt id

        Plan day depot ->
            "/plan/" ++ day ++ (Maybe.map (\d -> "?depot=" ++ String.fromInt d) depot |> Maybe.withDefault "")

        Dispatch day depot ->
            "/dispatch/" ++ day ++ (Maybe.map (\d -> "?depot=" ++ String.fromInt d) depot |> Maybe.withDefault "")

        PlanSheets day depot ->
            "/print/run-sheets/" ++ day ++ "/" ++ String.fromInt depot

        Customers ->
            "/customers"

        CustomerShow id ->
            "/customers/" ++ String.fromInt id

        CustomerNew ->
            "/customers/new"

        CustomerEdit id ->
            "/customers/" ++ String.fromInt id ++ "/edit"

        Drivers ->
            "/drivers"

        DriverShow id ->
            "/drivers/" ++ String.fromInt id

        DriverNew ->
            "/drivers/new"

        DriverEdit id ->
            "/drivers/" ++ String.fromInt id ++ "/edit"

        Schedule ->
            "/schedule"

        Maintenance ->
            "/maintenance"

        ReportOnTime ->
            "/reports/on-time"

        ReportFailures ->
            "/reports/failures"

        ReportUtilisation ->
            "/reports/utilisation"

        WorkOrderShow id ->
            "/work-orders/" ++ String.fromInt id

        WorkOrderNew ->
            "/work-orders/new"

        WorkOrderEdit id ->
            "/work-orders/" ++ String.fromInt id ++ "/edit"

        Vehicles ->
            "/vehicles"

        VehicleShow id ->
            "/vehicles/" ++ String.fromInt id

        VehicleNew ->
            "/vehicles/new"

        VehicleEdit id ->
            "/vehicles/" ++ String.fromInt id ++ "/edit"

        Exceptions ->
            "/exceptions"

        ExceptionShow id ->
            "/exceptions/" ++ String.fromInt id

        MyRoute ->
            "/my-route"

        MyStop id ->
            "/my-route/stops/" ++ String.fromInt id

        MyCheck ->
            "/my-route/check"

        MyCloseOut ->
            "/my-route/close-out"

        RouteCloseOut id ->
            "/routes/" ++ String.fromInt id ++ "/close-out"

        RouteCheck id ->
            "/routes/" ++ String.fromInt id ++ "/check"

        OrderImport Nothing ->
            "/orders/import"

        OrderImport (Just id) ->
            "/orders/import/" ++ String.fromInt id

        Audit ->
            "/audit"

        AdminUsers ->
            "/admin/users"

        AdminRoles ->
            "/admin/roles"

        AdminRules ->
            "/admin/rules"

        Settings ->
            "/settings"

        Search text ->
            Url.Builder.absolute [ "search" ] (List.filterMap identity [ Maybe.map (Url.Builder.string "q") text ])

        NotFound ->
            "/not-found"


{-| The side navigation's key for a route.
-}
key : Route -> String
key route =
    case route of
        Dashboard ->
            "dashboard"

        Orders ->
            "orders"

        OrderShow _ ->
            "orders"

        OrderNew ->
            "orders"

        OrderEdit _ ->
            "orders"

        OrderDuplicate _ ->
            "orders"

        DeliveryNote _ ->
            "orders"

        Routes ->
            "routes"

        RouteShow _ ->
            "routes"

        RouteSequence _ ->
            "routes"

        RunSheet _ ->
            "routes"

        Plan _ _ ->
            "plan"

        PlanSheets _ _ ->
            "plan"

        Dispatch _ _ ->
            "dispatch"

        Customers ->
            "customers"

        CustomerShow _ ->
            "customers"

        CustomerNew ->
            "customers"

        CustomerEdit _ ->
            "customers"

        Drivers ->
            "drivers"

        DriverShow _ ->
            "drivers"

        DriverNew ->
            "drivers"

        DriverEdit _ ->
            "drivers"

        Schedule ->
            "schedule"

        Maintenance ->
            "maintenance"

        ReportOnTime ->
            "reports-on-time"

        ReportFailures ->
            "reports-failures"

        ReportUtilisation ->
            "reports-utilisation"

        WorkOrderShow _ ->
            "work-orders"

        WorkOrderNew ->
            "work-orders"

        WorkOrderEdit _ ->
            "work-orders"

        Vehicles ->
            "vehicles"

        VehicleShow _ ->
            "vehicles"

        VehicleNew ->
            "vehicles"

        VehicleEdit _ ->
            "vehicles"

        Exceptions ->
            "exceptions"

        ExceptionShow _ ->
            "exceptions"

        MyRoute ->
            "my-route"

        MyStop _ ->
            "my-route"

        MyCheck ->
            "my-route"

        MyCloseOut ->
            "my-route"

        RouteCloseOut _ ->
            "routes"

        RouteCheck _ ->
            "routes"

        OrderImport _ ->
            "orders"

        Audit ->
            "audit"

        AdminUsers ->
            "admin-users"

        AdminRoles ->
            "admin-roles"

        AdminRules ->
            "admin-rules"

        Settings ->
            "settings"

        Search _ ->
            "search"

        NotFound ->
            "not-found"
