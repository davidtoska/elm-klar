module Route exposing (Route(..), fromUrl, toPath)

{-| The addresses of the application. They are real paths: the Go server answers
every path that is not `/api/...` with the application page.
-}

import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser, s)


type Route
    = Dashboard
    | Directory
    | Employee Int
    | Settings
    | NotFound


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Dashboard Parser.top
        , Parser.map Directory (s "people")
        , Parser.map Employee (s "people" </> Parser.int)
        , Parser.map Settings (s "settings")
        ]


fromUrl : Url -> Route
fromUrl url =
    Parser.parse parser url |> Maybe.withDefault NotFound


toPath : Route -> String
toPath route =
    case route of
        Dashboard ->
            "/"

        Directory ->
            "/people"

        Employee id ->
            "/people/" ++ String.fromInt id

        Settings ->
            "/settings"

        NotFound ->
            "/"
