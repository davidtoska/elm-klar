module Route exposing (Route(..), href, key, parse, permission, title)

{-| The addresses of Pulse: paths, not fragments (the Go server answers `index.html` for every
path that is not `/api` or a file). `Planned` is an address that belongs to a later slice: the
permission is checked, so a person without it sees No access naming it.
-}

import Klar.Locale as Locale exposing (Locale)
import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


type Route
    = Home
    | SignIn
    | Services
    | Service String
    | Settings
    | Planned { path : String, permission : String }
    | NotFound


parse : Url -> Route
parse url =
    Parser.parse parser url |> Maybe.withDefault NotFound


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Home Parser.top
        , Parser.map SignIn (Parser.s "sign-in")
        , Parser.map Services (Parser.s "services")
        , Parser.map (planned "/services/new" "service.edit") (Parser.s "services" </> Parser.s "new")
        , Parser.map (\k -> planned ("/services/" ++ k ++ "/edit") "service.edit") (Parser.s "services" </> Parser.string </> Parser.s "edit")
        , Parser.map Service (Parser.s "services" </> Parser.string)
        , Parser.map Settings (Parser.s "settings")
        , Parser.map (planned "/audit" "audit.read") (Parser.s "audit")
        , Parser.map (planned "/admin/users" "user.admin") (Parser.s "admin" </> Parser.s "users")
        ]


planned : String -> String -> Route
planned path needs =
    Planned { path = path, permission = needs }


href : Route -> String
href route =
    case route of
        Home ->
            "/"

        SignIn ->
            "/sign-in"

        Services ->
            "/services"

        Service k ->
            "/services/" ++ k

        Settings ->
            "/settings"

        Planned p ->
            p.path

        NotFound ->
            "/not-found"


{-| The permission a person needs to open the route, if any.
-}
permission : Route -> Maybe String
permission route =
    case route of
        Services ->
            Just "service.read"

        Service _ ->
            Just "service.read"

        Planned p ->
            Just p.permission

        _ ->
            Nothing


{-| The navigation entry the route belongs to.
-}
key : Route -> String
key route =
    case route of
        Service _ ->
            "services"

        Services ->
            "services"

        Settings ->
            "settings"

        _ ->
            ""


title : Locale -> Route -> String
title locale route =
    let
        pick en nb =
            Locale.pick locale { en = en, nb = nb }
    in
    case route of
        Home ->
            pick "Services" "Tjenester"

        SignIn ->
            pick "Sign in" "Logg inn"

        Services ->
            pick "Services" "Tjenester"

        Service k ->
            k

        Settings ->
            pick "Settings" "Innstillinger"

        Planned _ ->
            pick "No access" "Ingen tilgang"

        NotFound ->
            pick "Not found" "Finnes ikke"
