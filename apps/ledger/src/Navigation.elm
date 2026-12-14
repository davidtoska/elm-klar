module Navigation exposing (entries)

{-| The side navigation: only screens that are built, and only those the role may open.
-}

import Copy
import Klar.Icon as Icon
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Route exposing (Route)


entries : Settings -> List String -> List (SideNav.Entry Route msg)
entries settings permissions =
    let
        locale =
            Settings.locale settings

        item route icon =
            SideNav.item Route.ids { key = route, label = Route.title locale route, href = Route.href route }
                |> SideNav.withIcon icon

        audit =
            if List.member "audit" permissions then
                [ item Route.Audit Icon.shield ]

            else
                []
    in
    [ SideNav.section (Copy.navOverview locale)
        [ item Route.Dashboard Icon.barChart ]
    , SideNav.section (Copy.navAccounting locale)
        [ item Route.Accounts Icon.listTree
        , item Route.Journal Icon.fileText
        , item Route.Periods Icon.calendar
        ]
    , SideNav.section (Copy.navSales locale)
        [ item Route.Customers Icon.users
        , item Route.Invoices Icon.receipt
        ]
    , SideNav.section (Copy.navSystem locale)
        (audit ++ [ item Route.Settings Icon.settings ])
    ]
