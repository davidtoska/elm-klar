module Route exposing (Route(..), fromUrl, key, toPath)

{-| The addresses of Fleet. Paths, not fragments: the Go server answers every
non-API path with the application page.

After slice F1 the screens are sign-in, dashboard, orders, vehicles and settings;
the detail, form, board, exception, audit and driver addresses return with the slices
that own those screens (F8-F10, F23, F25 and later).

-}

import Url exposing (Url)
import Url.Parser as Parser exposing (Parser)


type Route
    = Dashboard
    | Orders
    | Vehicles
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
        , Parser.map Vehicles (Parser.s "vehicles")
        , Parser.map Settings (Parser.s "settings")
        ]


toPath : Route -> String
toPath route =
    case route of
        Dashboard ->
            "/"

        Orders ->
            "/orders"

        Vehicles ->
            "/vehicles"

        Settings ->
            "/settings"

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

        Vehicles ->
            "vehicles"

        Settings ->
            "settings"

        NotFound ->
            "not-found"
