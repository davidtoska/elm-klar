module Route exposing (Route(..), fromUrl, key, toPath)

{-| The addresses of Fleet. Paths, not fragments: the Go server answers every
non-API path with the application page.
-}

import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


type Route
    = Dashboard
    | Orders
    | OrderNew
    | OrderShow Int
    | OrderEdit Int
    | RouteBoard
    | RouteShow Int
    | Exceptions
    | Audit
    | Vehicles
    | VehicleNew
    | VehicleShow Int
    | VehicleEdit Int
    | Drivers
    | DriverShow Int
    | Settings
    | NotFound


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
        , Parser.map OrderShow (Parser.s "orders" </> Parser.int)
        , Parser.map RouteBoard (Parser.s "routes")
        , Parser.map RouteShow (Parser.s "routes" </> Parser.int)
        , Parser.map Exceptions (Parser.s "exceptions")
        , Parser.map Audit (Parser.s "audit")
        , Parser.map Vehicles (Parser.s "vehicles")
        , Parser.map VehicleNew (Parser.s "vehicles" </> Parser.s "new")
        , Parser.map VehicleEdit (Parser.s "vehicles" </> Parser.int </> Parser.s "edit")
        , Parser.map VehicleShow (Parser.s "vehicles" </> Parser.int)
        , Parser.map Drivers (Parser.s "drivers")
        , Parser.map DriverShow (Parser.s "drivers" </> Parser.int)
        , Parser.map Settings (Parser.s "settings")
        ]


toPath : Route -> String
toPath route =
    case route of
        Dashboard ->
            "/"

        Orders ->
            "/orders"

        OrderNew ->
            "/orders/new"

        OrderShow id ->
            "/orders/" ++ String.fromInt id

        OrderEdit id ->
            "/orders/" ++ String.fromInt id ++ "/edit"

        RouteBoard ->
            "/routes"

        RouteShow id ->
            "/routes/" ++ String.fromInt id

        Exceptions ->
            "/exceptions"

        Audit ->
            "/audit"

        Vehicles ->
            "/vehicles"

        VehicleNew ->
            "/vehicles/new"

        VehicleShow id ->
            "/vehicles/" ++ String.fromInt id

        VehicleEdit id ->
            "/vehicles/" ++ String.fromInt id ++ "/edit"

        Drivers ->
            "/drivers"

        DriverShow id ->
            "/drivers/" ++ String.fromInt id

        Settings ->
            "/settings"

        NotFound ->
            "/not-found"


{-| The side navigation's key for a route: a detail page belongs to its list.
-}
key : Route -> String
key route =
    case route of
        Dashboard ->
            "dashboard"

        Orders ->
            "orders"

        OrderNew ->
            "orders"

        OrderShow _ ->
            "orders"

        OrderEdit _ ->
            "orders"

        RouteBoard ->
            "routes"

        RouteShow _ ->
            "orders"

        Exceptions ->
            "exceptions"

        Audit ->
            "audit"

        Vehicles ->
            "vehicles"

        VehicleNew ->
            "vehicles"

        VehicleShow _ ->
            "vehicles"

        VehicleEdit _ ->
            "vehicles"

        Drivers ->
            "drivers"

        DriverShow _ ->
            "drivers"

        Settings ->
            "settings"

        NotFound ->
            "not-found"
