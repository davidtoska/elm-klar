module Navigation exposing (NavPage(..), entries, ids, pageFor, pageOf, searchBox)

{-| The side navigation: which entry a route lives under and which entries a person
sees. Screens the plan declares but no slice has built are in no entry.
-}

import Copy
import Klar.Icon as Icon
import Klar.Icon.Business
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.SideNav as SideNav
import Route exposing (Route)


type NavPage
    = Home
    | People
    | Organization
    | Inbox
    | Checklists
    | TimeOff
    | LeaveRequests
    | AbsenceCalendar
    | Policies
    | Balances
    | Reviews
    | Audit
    | Workforce
    | Absence
    | Equality
    | Pay
    | Documents
    | Users
    | Roles
    | Settings
    | Elsewhere


pageOf : Route -> NavPage
pageOf route =
    case route of
        Route.Dashboard ->
            Home

        Route.Settings ->
            Settings

        Route.Reviews ->
            Reviews

        Route.ReviewCycleNew ->
            Reviews

        Route.ReviewCycle _ ->
            Reviews

        Route.ReviewCycleEdit _ ->
            Reviews

        Route.Calibration _ ->
            Reviews

        Route.ReviewForm _ ->
            Reviews

        Route.Org ->
            Organization

        Route.Department _ ->
            Organization

        Route.Audit ->
            Audit

        Route.ReportWorkforce ->
            Workforce

        Route.ReportAbsence ->
            Absence

        Route.ReportEquality ->
            Equality

        Route.Pay ->
            Pay

        Route.PayBands ->
            Pay

        Route.PayRound _ ->
            Pay

        Route.Documents ->
            Documents

        Route.AdminUsers ->
            Users

        Route.AdminRoles _ ->
            Roles

        Route.Leave ->
            TimeOff

        Route.LeaveNew ->
            TimeOff

        Route.AbsenceNew Nothing ->
            TimeOff

        Route.LeaveEdit _ ->
            TimeOff

        Route.LeaveRequest _ ->
            TimeOff

        Route.LeaveRequests ->
            LeaveRequests

        Route.LeaveCalendar ->
            AbsenceCalendar

        Route.LeavePolicies ->
            Policies

        Route.LeaveBalances ->
            Balances

        Route.Inbox ->
            Inbox

        Route.Checklists ->
            Checklists

        Route.Checklist _ ->
            Checklists

        Route.Search ->
            Elsewhere

        Route.NotFound ->
            Elsewhere

        _ ->
            People


{-| `pageOf`, and for a leave request the entry it belongs to: one's own is under My time
off, another person's under Leave requests, and until it is loaded nothing is marked. The
people are employee ids: who is signed in, and whose request it is.
-}
pageFor : Maybe Int -> Maybe Int -> Route -> NavPage
pageFor me owner route =
    case route of
        Route.LeaveRequest _ ->
            if owner == Nothing then
                Elsewhere

            else if owner == me then
                TimeOff

            else
                LeaveRequests

        _ ->
            pageOf route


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

        Inbox ->
            "inbox"

        Checklists ->
            "checklists"

        LeaveRequests ->
            "leave-requests"

        AbsenceCalendar ->
            "leave-calendar"

        Policies ->
            "leave-policies"

        Balances ->
            "leave-balances"

        Reviews ->
            "reviews"

        Audit ->
            "audit"

        Workforce ->
            "report-workforce"

        Absence ->
            "report-absence"

        Equality ->
            "report-equality"

        Pay ->
            "pay"

        Documents ->
            "documents"

        Users ->
            "users"

        Roles ->
            "roles"

        Settings ->
            "settings"

        Elsewhere ->
            "elsewhere"


ids : Ids.Ids NavPage
ids =
    Ids.make
        { toKey = keyOf
        , fromKey =
            \key ->
                List.filter (\page -> keyOf page == key) [ Home, Inbox, Checklists, People, Organization, TimeOff, LeaveRequests, AbsenceCalendar, Policies, Balances, Reviews, Audit, Workforce, Absence, Equality, Pay, Documents, Users, Roles, Settings ] |> List.head
        }


entries : Locale -> List String -> Maybe Int -> List (SideNav.Entry NavPage msg)
entries lang permissions inbox =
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
    , counted inbox (item Inbox (pick "Innboks" "Inbox") Route.Inbox Icon.inbox)
    , item People (Copy.navDirectory lang) Route.Directory Icon.users
    , item Organization (pick "Organisasjon" "Organization") Route.Org Icon.building
    ]
        ++ only "leave.request" [ item TimeOff (pick "Mitt fravær" "My time off") Route.Leave Icon.calendar ]
        ++ (if List.member "leave.viewTeam" permissions || List.member "leave.viewAll" permissions then
                [ item LeaveRequests (pick "Fraværssøknader" "Leave requests") Route.LeaveRequests Icon.list ]

            else
                []
           )
        ++ only "calendar.view" [ item AbsenceCalendar (pick "Fraværskalender" "Absence calendar") Route.LeaveCalendar Icon.calendar ]
        ++ only "leave.viewAll" [ item Balances (pick "Saldo" "Leave balances") Route.LeaveBalances Icon.list ]
        ++ only "leave.manage" [ item Policies (pick "Permisjonsregler" "Leave policies") Route.LeavePolicies Icon.settings ]
        ++ only "checklists.work" [ item Checklists (pick "Opplæring og avslutning" "Onboarding and offboarding") Route.Checklists Icon.check ]
        ++ only "reviews.participate" [ item Reviews (Copy.navReviews lang) Route.Reviews Icon.layers ]
        ++ only "reports.view"
            [ item Workforce (pick "Ansatte og turnover" "Headcount and turnover") Route.ReportWorkforce Icon.barChart
            , item Absence (pick "Fravær (rapport)" "Absence report") Route.ReportAbsence Icon.pieChart
            ]
        ++ only "reports.compensation" [ item Equality (pick "Likestilling" "Equality statement") Route.ReportEquality Klar.Icon.Business.scale ]
        ++ only "compensation.viewAll" [ item Pay (pick "Lønn og bånd" "Pay and bands") Route.Pay Icon.dollarSign ]
        ++ (if List.member "employment.propose" permissions && not (List.member "compensation.viewAll" permissions) then
                [ item Pay (pick "Lønnsoppgjør" "Pay rounds") (Route.PayRound Nothing) Icon.dollarSign ]

            else
                []
           )
        ++ only "documents.manage" [ item Documents (pick "Dokumenter" "Documents") Route.Documents Icon.fileText ]
        ++ only "audit.view" [ item Audit (pick "Revisjonslogg" "Audit log") Route.Audit Icon.list ]
        ++ only "users.manage" [ item Users (pick "Brukere" "Users") Route.AdminUsers Icon.users ]
        ++ only "roles.manage" [ item Roles (pick "Roller og tillatelser" "Roles and permissions") (Route.AdminRoles Nothing) Icon.lock ]
        ++ [ item Settings (Copy.navSettings lang) Route.Settings Icon.settings ]


counted : Maybe Int -> SideNav.Entry NavPage msg -> SideNav.Entry NavPage msg
counted count entry =
    case count of
        Just 0 ->
            entry

        Just n ->
            SideNav.withCount n entry

        Nothing ->
            entry


{-| The DOM id of the search box of a page with a list: the `init` id of the table and
"-search" (Klar.Table).
-}
searchBox : Route -> Maybe String
searchBox route =
    case route of
        Route.Directory ->
            Just "directory-search"

        Route.Documents ->
            Just "documents-search"

        Route.LeaveRequests ->
            Just "leave-requests-search"

        Route.LeaveBalances ->
            Just "leave-balances-search"

        Route.Pay ->
            Just "pay-search"

        Route.Audit ->
            Just "audit-search"

        Route.AdminUsers ->
            Just "users-search"

        _ ->
            Nothing
