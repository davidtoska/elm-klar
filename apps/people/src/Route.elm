module Route exposing (Route(..), declared, href, isPrint, parse, queryOf, title, toPath, withQuery)

{-| The addresses of the application. They are real paths: the Go server answers
every path that is not `/api/...` with the application page.

`declared` lists the paths of the tier 1 screens of the plan that are not built yet.
They resolve to Not found and are in no navigation; the slice that builds one moves
its path into `parser` and out of `declared`.

-}

import Klar.Locale as Locale exposing (Locale)
import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), (<?>), Parser, s)
import Url.Parser.Query as Query


type Route
    = Dashboard
    | Directory
    | NewHire
    | PrintConfirmation Int
    | Employee Int
    | EmployeeJob Int
    | EmployeeActivity Int
    | EmployeeEdit Int
    | EmployeeChange Int
    | EmployeeHistory Int
    | EmployeeLeave Int
    | EmployeeReviews Int
    | EmployeeDocuments Int
    | Leave
    | LeaveNew
    | AbsenceNew (Maybe Int)
    | LeaveEdit Int
    | LeaveRequest Int
    | LeaveRequests
    | LeaveCalendar
    | LeavePolicies
    | LeaveBalances
    | Inbox
    | Checklists
    | Checklist Int
    | Org
    | Department Int
    | Reviews
    | ReviewCycleNew
    | ReviewCycle Int
    | ReviewCycleEdit Int
    | Calibration Int
    | ReviewForm Int
    | Audit
    | ReportWorkforce
    | ReportAbsence
    | ReportEquality
    | PrintEquality Int
    | Pay
    | PayBands
    | PayRound (Maybe Int)
    | Documents
    | AdminUsers
    | AdminRoles (Maybe Int)
    | Settings
    | Search
    | NotFound


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Dashboard Parser.top
        , Parser.map Directory (s "people")
        , Parser.map NewHire (s "people" </> s "new")
        , Parser.map PrintConfirmation (s "print" </> s "confirmation" </> Parser.int)
        , Parser.map EmployeeEdit (s "people" </> Parser.int </> s "edit")
        , Parser.map EmployeeChange (s "people" </> Parser.int </> s "change")
        , Parser.map EmployeeHistory (s "people" </> Parser.int </> s "history")
        , Parser.map EmployeeLeave (s "people" </> Parser.int </> s "leave")
        , Parser.map EmployeeReviews (s "people" </> Parser.int </> s "reviews")
        , Parser.map EmployeeDocuments (s "people" </> Parser.int </> s "documents")
        , Parser.map Documents (s "documents")
        , Parser.map Leave (s "leave")
        , Parser.map LeaveNew (s "leave" </> s "new")
        , Parser.map (AbsenceNew Nothing) (s "leave" </> s "absence")
        , Parser.map (AbsenceNew << Just) (s "people" </> Parser.int </> s "absence")
        , Parser.map LeaveEdit (s "leave" </> s "requests" </> Parser.int </> s "edit")
        , Parser.map LeaveRequest (s "leave" </> s "requests" </> Parser.int)
        , Parser.map LeaveRequests (s "leave" </> s "requests")
        , Parser.map LeaveCalendar (s "leave" </> s "calendar")
        , Parser.map LeavePolicies (s "leave" </> s "policies")
        , Parser.map LeaveBalances (s "leave" </> s "balances")
        , Parser.map Inbox (s "inbox")
        , Parser.map Checklists (s "checklists")
        , Parser.map Checklist (s "checklists" </> Parser.int)
        , Parser.map EmployeeJob (s "people" </> Parser.int </> s "job")
        , Parser.map EmployeeActivity (s "people" </> Parser.int </> s "activity")
        , Parser.map Employee (s "people" </> Parser.int)
        , Parser.map Org (s "org")
        , Parser.map Department (s "org" </> Parser.int)
        , Parser.map Org (s "departments")
        , Parser.map Department (s "departments" </> Parser.int)
        , Parser.map Reviews (s "reviews")
        , Parser.map ReviewCycleNew (s "reviews" </> s "cycles" </> s "new")
        , Parser.map ReviewCycleEdit (s "reviews" </> s "cycles" </> Parser.int </> s "edit")
        , Parser.map Calibration (s "reviews" </> s "cycles" </> Parser.int </> s "calibration")
        , Parser.map ReviewCycle (s "reviews" </> s "cycles" </> Parser.int)
        , Parser.map ReviewForm (s "reviews" </> s "forms" </> Parser.int)
        , Parser.map Audit (s "audit")
        , Parser.map ReportWorkforce (s "reports" </> s "workforce")
        , Parser.map ReportAbsence (s "reports" </> s "absence")
        , Parser.map ReportEquality (s "reports" </> s "equality")
        , Parser.map PrintEquality (s "print" </> s "equality" </> Parser.int)
        , Parser.map PayBands (s "pay" </> s "bands")
        , Parser.map (PayRound Nothing) (s "pay" </> s "rounds")
        , Parser.map (PayRound << Just) (s "pay" </> s "rounds" </> Parser.int)
        , Parser.map Pay (s "pay")
        , Parser.map AdminUsers (s "admin" </> s "users")
        , Parser.map AdminRoles (s "admin" </> s "roles" <?> Query.int "employee")
        , Parser.map Settings (s "settings")
        , Parser.map Search (s "search")
        ]


{-| Paths of screens the plan declares and no slice has built yet (section 4 of the
plan): "/people/new" (S18a), "/inbox" (S11a), "/org" (S8a), "/admin/roles" (S14a)
and the others of tier 1.
-}
declared : List String
declared =
    []


{-| The print documents are drawn without the shell.
-}
isPrint : Route -> Bool
isPrint route =
    case route of
        PrintConfirmation _ ->
            True

        PrintEquality _ ->
            True

        _ ->
            False


parse : Url -> Route
parse url =
    Parser.parse parser url |> Maybe.withDefault NotFound


href : Route -> String
href route =
    case route of
        Dashboard ->
            "/"

        Directory ->
            "/people"

        NewHire ->
            "/people/new"

        PrintConfirmation id ->
            "/print/confirmation/" ++ String.fromInt id

        Employee id ->
            "/people/" ++ String.fromInt id

        EmployeeJob id ->
            "/people/" ++ String.fromInt id ++ "/job"

        EmployeeActivity id ->
            "/people/" ++ String.fromInt id ++ "/activity"

        EmployeeEdit id ->
            "/people/" ++ String.fromInt id ++ "/edit"

        EmployeeChange id ->
            "/people/" ++ String.fromInt id ++ "/change"

        EmployeeHistory id ->
            "/people/" ++ String.fromInt id ++ "/history"

        EmployeeLeave id ->
            "/people/" ++ String.fromInt id ++ "/leave"

        EmployeeReviews id ->
            "/people/" ++ String.fromInt id ++ "/reviews"

        EmployeeDocuments id ->
            "/people/" ++ String.fromInt id ++ "/documents"

        Documents ->
            "/documents"

        Leave ->
            "/leave"

        LeaveNew ->
            "/leave/new"

        AbsenceNew Nothing ->
            "/leave/absence"

        AbsenceNew (Just id) ->
            "/people/" ++ String.fromInt id ++ "/absence"

        LeaveEdit id ->
            "/leave/requests/" ++ String.fromInt id ++ "/edit"

        LeaveRequest id ->
            "/leave/requests/" ++ String.fromInt id

        LeaveRequests ->
            "/leave/requests"

        LeaveCalendar ->
            "/leave/calendar"

        LeavePolicies ->
            "/leave/policies"

        LeaveBalances ->
            "/leave/balances"

        Inbox ->
            "/inbox"

        Checklists ->
            "/checklists"

        Checklist id ->
            "/checklists/" ++ String.fromInt id

        Org ->
            "/org"

        Department id ->
            "/org/" ++ String.fromInt id

        Reviews ->
            "/reviews"

        ReviewCycleNew ->
            "/reviews/cycles/new"

        ReviewCycle id ->
            "/reviews/cycles/" ++ String.fromInt id

        ReviewCycleEdit id ->
            "/reviews/cycles/" ++ String.fromInt id ++ "/edit"

        Calibration id ->
            "/reviews/cycles/" ++ String.fromInt id ++ "/calibration"

        ReviewForm id ->
            "/reviews/forms/" ++ String.fromInt id

        Audit ->
            "/audit"

        ReportWorkforce ->
            "/reports/workforce"

        ReportAbsence ->
            "/reports/absence"

        ReportEquality ->
            "/reports/equality"

        PrintEquality year ->
            "/print/equality/" ++ String.fromInt year

        Pay ->
            "/pay"

        PayBands ->
            "/pay/bands"

        PayRound Nothing ->
            "/pay/rounds"

        PayRound (Just id) ->
            "/pay/rounds/" ++ String.fromInt id

        AdminUsers ->
            "/admin/users"

        AdminRoles Nothing ->
            "/admin/roles"

        AdminRoles (Just id) ->
            "/admin/roles?employee=" ++ String.fromInt id

        Settings ->
            "/settings"

        Search ->
            "/search"

        NotFound ->
            "/not-found"


{-| What follows the `?` of an address, without it.
-}
queryOf : Url -> String
queryOf url =
    Maybe.withDefault "" url.query


{-| A query as the end of an address: empty stays empty.
-}
withQuery : String -> String
withQuery query =
    if String.isEmpty query then
        ""

    else
        "?" ++ query


toPath : Route -> String
toPath =
    href


{-| The document title is `<page> - People`.
-}
title : Locale -> Route -> String
title locale route =
    let
        pick nb en =
            Locale.pick locale { nb = nb, en = en }

        page =
            case route of
                Dashboard ->
                    pick "Oversikt" "Home"

                Directory ->
                    pick "Ansatte" "Directory"

                NewHire ->
                    pick "Ny ansatt" "New hire"

                PrintConfirmation _ ->
                    pick "Ansettelsesbekreftelse" "Employment confirmation"

                Employee _ ->
                    pick "Ansatt" "Employee"

                EmployeeJob _ ->
                    pick "Stilling og lønn" "Job and pay"

                EmployeeActivity _ ->
                    pick "Aktivitet" "Activity"

                EmployeeEdit _ ->
                    pick "Rediger personopplysninger" "Edit personal details"

                EmployeeChange _ ->
                    pick "Endre stilling eller lønn" "Change job or pay"

                EmployeeHistory _ ->
                    pick "Historikk" "History"

                EmployeeLeave _ ->
                    pick "Fravær" "Time off"

                EmployeeReviews _ ->
                    pick "Vurderinger" "Reviews"

                EmployeeDocuments _ ->
                    pick "Dokumenter" "Documents"

                Documents ->
                    pick "Dokumenter" "Documents"

                Leave ->
                    pick "Mitt fravær" "My time off"

                LeaveNew ->
                    pick "Søk om fravær" "Request time off"

                AbsenceNew _ ->
                    pick "Meld fravær" "Report absence"

                LeaveEdit _ ->
                    pick "Endre fraværssøknad" "Change leave request"

                LeaveRequest _ ->
                    pick "Fraværssøknad" "Leave request"

                LeaveRequests ->
                    pick "Fraværssøknader" "Leave requests"

                LeaveCalendar ->
                    pick "Fraværskalender" "Absence calendar"

                LeavePolicies ->
                    pick "Permisjonsregler" "Leave policies"

                LeaveBalances ->
                    pick "Saldo" "Leave balances"

                Inbox ->
                    pick "Innboks" "Inbox"

                Checklists ->
                    pick "Opplæring og avslutning" "Onboarding and offboarding"

                Checklist _ ->
                    pick "Sjekkliste" "Checklist"

                Org ->
                    pick "Organisasjon" "Organization"

                Department _ ->
                    pick "Avdeling" "Department"

                Reviews ->
                    pick "Vurderinger" "Reviews"

                ReviewCycleNew ->
                    pick "Ny vurderingssyklus" "New review cycle"

                ReviewCycle _ ->
                    pick "Vurderingssyklus" "Review cycle"

                ReviewCycleEdit _ ->
                    pick "Endre vurderingssyklus" "Edit review cycle"

                Calibration _ ->
                    pick "Kalibrering" "Calibration"

                ReviewForm _ ->
                    pick "Vurderingsskjema" "Review form"

                Audit ->
                    pick "Revisjonslogg" "Audit log"

                ReportWorkforce ->
                    pick "Ansatte og turnover" "Headcount and turnover"

                ReportAbsence ->
                    pick "Fravær" "Absence"

                ReportEquality ->
                    pick "Likestillingsredegjørelse" "Equality statement"

                PrintEquality year ->
                    pick "Likestillingsredegjørelse " "Equality statement " ++ String.fromInt year

                Pay ->
                    pick "Lønn og bånd" "Pay and bands"

                PayBands ->
                    pick "Lønnsbånd" "Salary bands"

                PayRound Nothing ->
                    pick "Lønnsoppgjør" "Pay rounds"

                PayRound (Just _) ->
                    pick "Lønnsoppgjør" "Pay round"

                AdminUsers ->
                    pick "Brukere" "Users"

                AdminRoles _ ->
                    pick "Roller og tillatelser" "Roles and permissions"

                Settings ->
                    pick "Innstillinger" "Settings"

                Search ->
                    pick "Søk" "Search"

                NotFound ->
                    pick "Finnes ikke" "Not found"
    in
    page ++ " - People"
