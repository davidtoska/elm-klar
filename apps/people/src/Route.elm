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
    | EmployeeNew
    | EmployeeEdit Int
    | Departments
    | Department Int
    | Leave
    | Reviews
    | Approvals
    | Audit
    | Settings
    | NotFound


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Dashboard Parser.top
        , Parser.map Directory (s "people")
        , Parser.map EmployeeNew (s "people" </> s "new")
        , Parser.map EmployeeEdit (s "people" </> Parser.int </> s "edit")
        , Parser.map Employee (s "people" </> Parser.int)
        , Parser.map Departments (s "departments")
        , Parser.map Department (s "departments" </> Parser.int)
        , Parser.map Leave (s "leave")
        , Parser.map Reviews (s "reviews")
        , Parser.map Approvals (s "approvals")
        , Parser.map Audit (s "audit")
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

        EmployeeNew ->
            "/people/new"

        EmployeeEdit id ->
            "/people/" ++ String.fromInt id ++ "/edit"

        Departments ->
            "/departments"

        Department id ->
            "/departments/" ++ String.fromInt id

        Leave ->
            "/leave"

        Reviews ->
            "/reviews"

        Approvals ->
            "/approvals"

        Audit ->
            "/audit"

        Settings ->
            "/settings"

        NotFound ->
            "/"
