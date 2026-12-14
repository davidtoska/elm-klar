module Route exposing (Route(..), all, href, ids, parse, queryOf, section, title, toString)

{-| The addresses of the application: real paths (`/tenants`), parsed with `Url.Parser`
(recipe 10). `parse (href route)` is the route, for every route; an address no screen owns is
`NotFound`. Only screens that are built have a route: the others arrive with their slices.
-}

import Copy
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Url exposing (Url)
import Url.Parser as Parser exposing (Parser)


type Route
    = Home
    | SignIn
    | Tenants
    | NotFound


{-| The routes of the side navigation.
-}
all : List Route
all =
    [ Tenants ]


{-| The entry of the side navigation a route belongs to.
-}
section : Route -> Route
section route =
    route


{-| The path without its first slash; also the id of a navigation entry.
-}
toString : Route -> String
toString route =
    case route of
        Home ->
            ""

        SignIn ->
            "sign-in"

        Tenants ->
            "tenants"

        NotFound ->
            "not-found"


href : Route -> String
href route =
    "/" ++ toString route


{-| The side navigation knows only its own entries.
-}
ids : Ids Route
ids =
    Ids.list toString (Home :: SignIn :: NotFound :: all)


{-| The page's own query: what follows the `?`, without the `?`.
-}
queryOf : Url -> String
queryOf url =
    Maybe.withDefault "" url.query


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Home Parser.top
        , Parser.map SignIn (Parser.s "sign-in")
        , Parser.map Tenants (Parser.s "tenants")
        ]


parse : Url -> Route
parse url =
    Parser.parse parser url |> Maybe.withDefault NotFound


{-| The name of the screen: the heading, the navigation entry and the document title.
-}
title : Locale -> Route -> String
title locale route =
    case route of
        Home ->
            Copy.tenants locale

        SignIn ->
            Copy.signIn locale

        Tenants ->
            Copy.tenants locale

        NotFound ->
            Copy.notFound locale
