module Route exposing (Route(..), all, allowed, home, href, ids, parse, permission, queryOf, section, title, toString)

{-| The addresses of the application: real paths (`/students/12`), parsed with `Url.Parser`
(recipe 10). `parse (href route)` is the route for every route; an address no screen owns is
`NotFound`. Only screens that are built have a route.
-}

import Copy
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale exposing (Locale)
import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


type Route
    = Start
    | Students
    | StudentNew
    | StudentDetail Int
    | StudentEdit Int
    | Guardians
    | GuardianDetail Int
    | Portal
    | Settings
    | NotFound


{-| The routes of the side navigation.
-}
all : List Route
all =
    [ Start, Students, Guardians, Portal, Settings ]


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

        StudentNew ->
            Just "student.write"

        StudentDetail _ ->
            Just "student.read"

        StudentEdit _ ->
            Just "student.write"

        Guardians ->
            Just "guardian.read"

        GuardianDetail _ ->
            Just "guardian.read"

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

        StudentNew ->
            Students

        StudentEdit _ ->
            Students

        GuardianDetail _ ->
            Guardians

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

        StudentNew ->
            "students/new"

        StudentDetail id ->
            "students/" ++ String.fromInt id

        StudentEdit id ->
            "students/" ++ String.fromInt id ++ "/edit"

        Guardians ->
            "guardians"

        GuardianDetail id ->
            "guardians/" ++ String.fromInt id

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
        , Parser.map StudentNew (Parser.s "students" </> Parser.s "new")
        , Parser.map StudentDetail (Parser.s "students" </> Parser.int)
        , Parser.map StudentEdit (Parser.s "students" </> Parser.int </> Parser.s "edit")
        , Parser.map Guardians (Parser.s "guardians")
        , Parser.map GuardianDetail (Parser.s "guardians" </> Parser.int)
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

        StudentNew ->
            Locale.pick locale { nb = "Ny elev", en = "New student" }

        StudentDetail _ ->
            Copy.student locale

        StudentEdit _ ->
            Locale.pick locale { nb = "Rediger elev", en = "Edit student" }

        Guardians ->
            Copy.guardians locale

        GuardianDetail _ ->
            Copy.guardian locale

        Portal ->
            Copy.portalHome locale

        Settings ->
            Copy.settings locale

        NotFound ->
            Copy.notFound locale
