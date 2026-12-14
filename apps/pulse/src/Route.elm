module Route exposing (Route(..), fromUrl, key, toPath)

{-| The addresses of Pulse. Paths, not fragments: the Go server answers every non-API path
with the application page.
-}

import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


type Route
    = Overview
    | Metrics
    | Logs
    | Incidents
    | IncidentShow Int
    | Settings
    | NotFound


fromUrl : Url -> Route
fromUrl url =
    Parser.parse parser url |> Maybe.withDefault NotFound


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Overview Parser.top
        , Parser.map Metrics (Parser.s "metrics")
        , Parser.map Logs (Parser.s "logs")
        , Parser.map Incidents (Parser.s "incidents")
        , Parser.map IncidentShow (Parser.s "incidents" </> Parser.int)
        , Parser.map Settings (Parser.s "settings")
        ]


toPath : Route -> String
toPath route =
    case route of
        Overview ->
            "/"

        Metrics ->
            "/metrics"

        Logs ->
            "/logs"

        Incidents ->
            "/incidents"

        IncidentShow id ->
            "/incidents/" ++ String.fromInt id

        Settings ->
            "/settings"

        NotFound ->
            "/not-found"


{-| The side navigation's key: a detail page belongs to its list.
-}
key : Route -> String
key route =
    case route of
        Overview ->
            "overview"

        Metrics ->
            "metrics"

        Logs ->
            "logs"

        Incidents ->
            "incidents"

        IncidentShow _ ->
            "incidents"

        Settings ->
            "settings"

        NotFound ->
            "not-found"
