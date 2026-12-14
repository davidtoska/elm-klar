module Navigation exposing (NavPage, entries, ids, pageOf)

{-| The side navigation: which entry a route lives under and which entries a person
sees. Screens the plan declares but no slice has built are in no entry.
-}

import Copy
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.SideNav as SideNav
import Route exposing (Route)


type NavPage
    = Home
    | People
    | Organization
    | TimeOff
    | Approvals
    | Reviews
    | Audit
    | Settings


pageOf : Route -> NavPage
pageOf route =
    case route of
        Route.Dashboard ->
            Home

        Route.Settings ->
            Settings

        Route.Leave ->
            TimeOff

        Route.Reviews ->
            Reviews

        Route.Departments ->
            Organization

        Route.Department _ ->
            Organization

        Route.Approvals ->
            Approvals

        Route.Audit ->
            Audit

        _ ->
            People


keyOf : NavPage -> String
keyOf page =
    case page of
        Home ->
            "dashboard"

        People ->
            "directory"

        Organization ->
            "departments"

        TimeOff ->
            "leave"

        Approvals ->
            "approvals"

        Reviews ->
            "reviews"

        Audit ->
            "audit"

        Settings ->
            "settings"


ids : Ids.Ids NavPage
ids =
    Ids.make
        { toKey = keyOf
        , fromKey =
            \key ->
                List.filter (\page -> keyOf page == key) [ Home, People, Organization, TimeOff, Approvals, Reviews, Audit, Settings ] |> List.head
        }


entries : Locale -> List String -> List (SideNav.Entry NavPage msg)
entries lang permissions =
    let
        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        item page label route icon =
            SideNav.item ids { key = page, label = label, href = Route.href route } |> SideNav.withIcon icon

        only permission list =
            if List.member permission permissions then
                list

            else
                []
    in
    [ item Home (Copy.navDashboard lang) Route.Dashboard Icon.home
    , item People (Copy.navDirectory lang) Route.Directory Icon.users
    , item Organization (pick "Organisasjon" "Organization") Route.Departments Icon.building
    , item TimeOff (Copy.navLeave lang) Route.Leave Icon.calendar
    ]
        ++ only "leave.approve" [ item Approvals (pick "Godkjenninger" "Leave approvals") Route.Approvals Icon.check ]
        ++ [ item Reviews (Copy.navReviews lang) Route.Reviews Icon.layers ]
        ++ only "audit.view" [ item Audit (pick "Revisjonslogg" "Audit log") Route.Audit Icon.list ]
        ++ [ item Settings (Copy.navSettings lang) Route.Settings Icon.settings ]
