module Route exposing (Route(..), all, allowed, home, href, ids, parse, permission, queryOf, section, title, toString)

{-| The addresses of the application: real paths (`/students/12`), parsed with `Url.Parser`
(recipe 10). `parse (href route)` is the route for every route; an address no screen owns is
`NotFound`. Only screens that are built have a route.
-}

import Copy
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


type Route
    = Start
    | Students
    | StudentDetail Int
    | Portal
    | Settings
    | NotFound


{-| The routes of the side navigation.
-}
all : List Route
all =
    [ Start, Students, Portal, Settings ]


{-| The first page of a person: the portal for a guardian, the start page for staff.
-}
home : Bool -> Route
home isGuardian =
    if isGuardian then
        Portal

    else
        Start


{-| The permission a route needs; `Nothing` for the routes everyone signed in may open.
-}
permission : Route -> Maybe String
permission route =
    case route of
        Start ->
            Just "section.read"

        Students ->
            Just "student.read"

        StudentDetail _ ->
            Just "student.read"

        Portal ->
            Just "portal.read"

        Settings ->
            Nothing

        NotFound ->
            Nothing


allowed : List String -> Route -> Bool
allowed granted route =
    permission route |> Maybe.map (\p -> List.member p granted) |> Maybe.withDefault True


{-| The entry of the side navigation a route belongs to.
-}
section : Route -> Route
section route =
    case route of
        StudentDetail _ ->
            Students

        other ->
            other


{-| The path without its first slash; also the id of a navigation entry.
-}
toString : Route -> String
toString route =
    case route of
        Start ->
            ""

        Students ->
            "students"

        StudentDetail id ->
            "students/" ++ String.fromInt id

        Portal ->
            "portal"

        Settings ->
            "settings"

        NotFound ->
            "not-found"


href : Route -> String
href route =
    "/" ++ toString route


{-| The side navigation knows only its own entries.
-}
ids : Ids Route
ids =
    Ids.list toString (NotFound :: all)


{-| The page's own query: what follows the `?`, without the `?`.
-}
queryOf : Url -> String
queryOf url =
    Maybe.withDefault "" url.query


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Start Parser.top
        , Parser.map Students (Parser.s "students")
        , Parser.map StudentDetail (Parser.s "students" </> Parser.int)
        , Parser.map Portal (Parser.s "portal")
        , Parser.map Settings (Parser.s "settings")
        ]


parse : Url -> Route
parse url =
    Parser.parse parser url |> Maybe.withDefault NotFound


{-| The name of the screen: the heading, the navigation entry and the document title.
-}
title : Locale -> Route -> String
title locale route =
    case route of
        Start ->
            Copy.start locale

        Students ->
            Copy.students locale

        StudentDetail _ ->
            Copy.student locale

        Portal ->
            Copy.portalHome locale

        Settings ->
            Copy.settings locale

        NotFound ->
            Copy.notFound locale
