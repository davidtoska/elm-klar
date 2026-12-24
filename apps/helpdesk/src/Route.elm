module Route exposing (Route(..), back, fromUrl, href, key, listQuery, permission, title)

{-| The pages of the application. A route is a path (`/tickets/12`); the server answers
`index.html` for every path that is not a file or `/api/`. The ticket list keeps its filters, sort and page in the
query part of its own address, so a list can be linked and Back restores it.
-}

import Klar.Locale as Locale exposing (Locale)
import Route.Inbox
import Route.Query
import Route.Sla
import Url exposing (Url)


type Route
    = SignIn
    | Dashboard
    | Inbox String (Maybe Int)
    | Macros
    | MacroNew
    | MacroEdit Int
    | Views
    | Sla Route.Sla.Place
    | Audit
    | Print Int
    | AutomationRuns
    | Automations
    | AutomationNew
    | AutomationEdit Int
    | Users
    | UserEdit Int
    | Roles
    | Queues
    | Tags
    | Topics
    | Tickets String
    | Ticket Int
    | TicketAssist Int
    | TicketMerge Int (Maybe Int)
    | NewTicket
    | Customers String
    | Customer Int
    | CustomerNew
    | CustomerEdit Int
    | CustomerImport
    | Organisations String
    | Organisation Int
    | OrganisationNew
    | OrganisationEdit Int
    | Settings
    | Notifications
    | Search String
    | Kb (Maybe Int)
    | KbArticle Int
    | KbNew
    | KbEdit Int
    | KbHistory Int
    | ReportSla String
    | ReportVolume String
    | ReportCsat String
    | ReportAgents String
    | Shifts String
    | Survey String
    | NotFound


fromUrl : Url -> Route
fromUrl url =
    let
        path =
            url.path

        query =
            Maybe.withDefault "" url.query
    in
    case String.split "/" path |> List.filter ((/=) "") of
        [] ->
            Dashboard

        [ "sign-in" ] ->
            SignIn

        [ "queue" ] ->
            Inbox "needsReply" Nothing

        [ "inbox" ] ->
            Inbox "needsReply" (Route.Query.int "t" query)

        [ "inbox", view ] ->
            if Route.Inbox.known view then
                Inbox view (Route.Query.int "t" query)

            else
                NotFound

        [ "macros" ] ->
            Macros

        [ "macros", "new" ] ->
            MacroNew

        [ "macros", id ] ->
            String.toInt id |> Maybe.map MacroEdit |> Maybe.withDefault NotFound

        [ "views" ] ->
            Views

        "sla" :: rest ->
            Route.Sla.parse rest |> Maybe.map Sla |> Maybe.withDefault NotFound

        [ "audit" ] ->
            Audit

        [ "print", "ticket", id ] ->
            String.toInt id |> Maybe.map Print |> Maybe.withDefault NotFound

        [ "automations" ] ->
            Automations

        [ "automations", "runs" ] ->
            AutomationRuns

        [ "automations", "new" ] ->
            AutomationNew

        [ "automations", id ] ->
            String.toInt id |> Maybe.map AutomationEdit |> Maybe.withDefault NotFound

        [ "admin", "users" ] ->
            Users

        [ "admin", "users", id ] ->
            String.toInt id |> Maybe.map UserEdit |> Maybe.withDefault NotFound

        [ "admin", "roles" ] ->
            Roles

        [ "admin", "queues" ] ->
            Queues

        [ "admin", "tags" ] ->
            Tags

        [ "admin", "reasons" ] ->
            Topics

        [ "tickets" ] ->
            Tickets query

        [ "tickets", "new" ] ->
            NewTicket

        [ "tickets", id ] ->
            String.toInt id |> Maybe.map Ticket |> Maybe.withDefault NotFound

        [ "tickets", id, "assist" ] ->
            String.toInt id |> Maybe.map TicketAssist |> Maybe.withDefault NotFound

        [ "tickets", id, "merge" ] ->
            String.toInt id |> Maybe.map (\n -> TicketMerge n (Route.Query.int "target" query)) |> Maybe.withDefault NotFound

        [ "customers" ] ->
            Customers query

        [ "customers", "new" ] ->
            CustomerNew

        [ "customers", "import" ] ->
            CustomerImport

        [ "customers", id, "edit" ] ->
            String.toInt id |> Maybe.map CustomerEdit |> Maybe.withDefault NotFound

        [ "customers", id ] ->
            String.toInt id |> Maybe.map Customer |> Maybe.withDefault NotFound

        [ "organisations" ] ->
            Organisations query

        [ "organisations", "new" ] ->
            OrganisationNew

        [ "organisations", id ] ->
            String.toInt id |> Maybe.map Organisation |> Maybe.withDefault NotFound

        [ "organisations", id, "edit" ] ->
            String.toInt id |> Maybe.map OrganisationEdit |> Maybe.withDefault NotFound

        [ "settings" ] ->
            Settings

        [ "notifications" ] ->
            Notifications

        [ "search" ] ->
            Search (Route.Query.text "q" query |> Maybe.withDefault "")

        [ "kb" ] ->
            Kb Nothing

        [ "kb", "new" ] ->
            KbNew

        [ "kb", id, "edit" ] ->
            String.toInt id |> Maybe.map KbEdit |> Maybe.withDefault NotFound

        [ "kb", id, "history" ] ->
            String.toInt id |> Maybe.map KbHistory |> Maybe.withDefault NotFound

        [ "kb", "category", id ] ->
            String.toInt id |> Maybe.map (Just >> Kb) |> Maybe.withDefault NotFound

        [ "kb", id ] ->
            String.toInt id |> Maybe.map KbArticle |> Maybe.withDefault NotFound

        [ "shifts" ] ->
            Shifts query

        [ "survey", token ] ->
            Survey token

        [ "reports", "sla" ] ->
            ReportSla query

        [ "reports", "volume" ] ->
            ReportVolume query

        [ "reports", "csat" ] ->
            ReportCsat query

        [ "reports", "agents" ] ->
            ReportAgents query

        _ ->
            NotFound


{-| The permission a page needs beyond a session. Without it the page is No access and
the navigation has no entry for it; the server decides anyway.
-}
permission : Route -> Maybe String
permission route =
    case route of
        Macros ->
            Just "macro.write"

        MacroNew ->
            Just "macro.write"

        MacroEdit _ ->
            Just "macro.write"

        Sla _ ->
            Just "sla.write"

        Audit ->
            Just "audit.read"

        TicketMerge _ _ ->
            Just "ticket.merge"

        Print _ ->
            Just "ticket.read"

        AutomationRuns ->
            Just "automation.read"

        Automations ->
            Just "automation.read"

        AutomationNew ->
            Just "automation.write"

        AutomationEdit _ ->
            Just "automation.write"

        Users ->
            Just "user.manage"

        UserEdit _ ->
            Just "user.manage"

        Roles ->
            Just "user.manage"

        Queues ->
            Just "queue.manage"

        Tags ->
            Just "tag.manage"

        Topics ->
            Just "tag.manage"

        NewTicket ->
            Just "ticket.create"

        CustomerNew ->
            Just "customer.write"

        CustomerEdit _ ->
            Just "customer.write"

        CustomerImport ->
            Just "customer.import"

        OrganisationNew ->
            Just "organisation.write"

        OrganisationEdit _ ->
            Just "organisation.write"

        KbNew ->
            Just "kb.write"

        KbEdit _ ->
            Just "kb.write"

        _ ->
            Nothing


href : Route -> String
href route =
    case route of
        SignIn ->
            "/sign-in"

        Dashboard ->
            "/"

        Inbox view selected ->
            (if view == "needsReply" then
                "/inbox"

             else
                "/inbox/" ++ view
            )
                ++ (case selected of
                        Just id ->
                            "?t=" ++ String.fromInt id

                        Nothing ->
                            ""
                   )

        Macros ->
            "/macros"

        MacroNew ->
            "/macros/new"

        MacroEdit id ->
            "/macros/" ++ String.fromInt id

        Views ->
            "/views"

        Sla place ->
            Route.Sla.path place

        Audit ->
            "/audit"

        Print id ->
            "/print/ticket/" ++ String.fromInt id

        AutomationRuns ->
            "/automations/runs"

        Automations ->
            "/automations"

        AutomationNew ->
            "/automations/new"

        AutomationEdit id ->
            "/automations/" ++ String.fromInt id

        Users ->
            "/admin/users"

        UserEdit id ->
            "/admin/users/" ++ String.fromInt id

        Roles ->
            "/admin/roles"

        Queues ->
            "/admin/queues"

        Tags ->
            "/admin/tags"

        Topics ->
            "/admin/reasons"

        Tickets query ->
            Route.Query.withQuery "/tickets" query

        Ticket id ->
            "/tickets/" ++ String.fromInt id

        TicketAssist id ->
            "/tickets/" ++ String.fromInt id ++ "/assist"

        TicketMerge id target ->
            "/tickets/" ++ String.fromInt id ++ "/merge" ++ (Maybe.map (\t -> "?target=" ++ String.fromInt t) target |> Maybe.withDefault "")

        NewTicket ->
            "/tickets/new"

        Customers query ->
            Route.Query.withQuery "/customers" query

        Customer id ->
            "/customers/" ++ String.fromInt id

        CustomerNew ->
            "/customers/new"

        CustomerEdit id ->
            "/customers/" ++ String.fromInt id ++ "/edit"

        CustomerImport ->
            "/customers/import"

        Organisations query ->
            Route.Query.withQuery "/organisations" query

        Organisation id ->
            "/organisations/" ++ String.fromInt id

        OrganisationNew ->
            "/organisations/new"

        OrganisationEdit id ->
            "/organisations/" ++ String.fromInt id ++ "/edit"

        Settings ->
            "/settings"

        Notifications ->
            "/notifications"

        Kb Nothing ->
            "/kb"

        Kb (Just id) ->
            "/kb/category/" ++ String.fromInt id

        KbArticle id ->
            "/kb/" ++ String.fromInt id

        KbNew ->
            "/kb/new"

        KbEdit id ->
            "/kb/" ++ String.fromInt id ++ "/edit"

        KbHistory id ->
            "/kb/" ++ String.fromInt id ++ "/history"

        Search "" ->
            "/search"

        Search text ->
            "/search?q=" ++ Url.percentEncode text

        ReportSla query ->
            Route.Query.withQuery "/reports/sla" query

        ReportVolume query ->
            Route.Query.withQuery "/reports/volume" query

        ReportCsat query ->
            Route.Query.withQuery "/reports/csat" query

        ReportAgents query ->
            Route.Query.withQuery "/reports/agents" query

        Shifts query ->
            Route.Query.withQuery "/shifts" query

        Survey token ->
            "/survey/" ++ token

        NotFound ->
            "/"


{-| The query part of the address of a list page.
-}
listQuery : Route -> String
listQuery route =
    case route of
        Customers q ->
            q

        Organisations q ->
            q

        Tickets q ->
            q

        _ ->
            ""


{-| The menu entry a route belongs to: a ticket and the list are both "Tickets".
-}
key : Route -> Route
key route =
    case route of
        Tickets _ ->
            Tickets ""

        Ticket _ ->
            Tickets ""

        TicketAssist _ ->
            Tickets ""

        TicketMerge _ _ ->
            Tickets ""

        NewTicket ->
            Tickets ""

        Customers _ ->
            Customers ""

        Customer _ ->
            Customers ""

        CustomerNew ->
            Customers ""

        CustomerEdit _ ->
            Customers ""

        CustomerImport ->
            Customers ""

        Organisations _ ->
            Organisations ""

        Organisation _ ->
            Organisations ""

        OrganisationNew ->
            Organisations ""

        OrganisationEdit _ ->
            Organisations ""

        UserEdit _ ->
            Users

        Kb _ ->
            Kb Nothing

        KbArticle _ ->
            Kb Nothing

        KbNew ->
            Kb Nothing

        KbEdit _ ->
            Kb Nothing

        KbHistory _ ->
            Kb Nothing

        AutomationRuns ->
            Automations

        AutomationNew ->
            Automations

        AutomationEdit _ ->
            Automations

        MacroNew ->
            Macros

        MacroEdit _ ->
            Macros

        Inbox view _ ->
            -- a pinned view has its own entry in the navigation
            if Route.Inbox.isSaved view then
                Inbox view Nothing

            else
                Inbox "needsReply" Nothing

        Sla _ ->
            Sla Route.Sla.Overview

        ReportSla _ ->
            ReportSla ""

        ReportVolume _ ->
            ReportVolume ""

        ReportCsat _ ->
            ReportCsat ""

        ReportAgents _ ->
            ReportAgents ""

        Shifts _ ->
            Shifts ""

        other ->
            other


{-| A page's back link: the address with "Back to macros", "Back to customer #7".
-}
back : Locale -> Route -> { href : String, label : String }
back locale route =
    let
        name =
            title locale route

        second =
            String.slice 1 2 name

        -- "tickets", but "SLA plans" keeps its capitals.
        inSentence =
            if String.toUpper second == second then
                name

            else
                String.toLower (String.left 1 name) ++ String.dropLeft 1 name
    in
    { href = href route
    , label = Locale.pick locale { nb = "Tilbake til ", en = "Back to " } ++ inSentence
    }


title : Locale -> Route -> String
title locale route =
    case route of
        SignIn ->
            Locale.pick locale { nb = "Logg inn", en = "Sign in" }

        Dashboard ->
            Locale.pick locale { nb = "Oversikt", en = "Dashboard" }

        Inbox _ _ ->
            Locale.pick locale { nb = "Innboks", en = "Inbox" }

        Macros ->
            Locale.pick locale { nb = "Makroer", en = "Macros" }

        MacroNew ->
            Locale.pick locale { nb = "Ny makro", en = "New macro" }

        MacroEdit _ ->
            Locale.pick locale { nb = "Rediger makro", en = "Edit macro" }

        Views ->
            Locale.pick locale { nb = "Lagrede visninger", en = "Saved views" }

        Sla place ->
            Route.Sla.title locale place

        Audit ->
            Locale.pick locale { nb = "Revisjonslogg", en = "Audit log" }

        Print id ->
            Locale.pick locale { nb = "Utskrift av sak ", en = "Print ticket " } ++ String.fromInt id

        AutomationRuns ->
            Locale.pick locale { nb = "Kjøringer", en = "Automation runs" }

        Automations ->
            Locale.pick locale { nb = "Automatiseringer", en = "Automations" }

        AutomationNew ->
            Locale.pick locale { nb = "Ny automatisering", en = "New automation" }

        AutomationEdit _ ->
            Locale.pick locale { nb = "Rediger automatisering", en = "Edit automation" }

        Users ->
            Locale.pick locale { nb = "Brukere", en = "Users" }

        UserEdit id ->
            Locale.pick locale { nb = "Bruker #", en = "User #" } ++ String.fromInt id

        Roles ->
            Locale.pick locale { nb = "Roller", en = "Roles" }

        Queues ->
            Locale.pick locale { nb = "Køer", en = "Queues" }

        Tags ->
            Locale.pick locale { nb = "Merker", en = "Tags" }

        Topics ->
            Locale.pick locale { nb = "Kontaktårsaker", en = "Contact reasons" }

        Tickets _ ->
            Locale.pick locale { nb = "Saker", en = "Tickets" }

        Ticket id ->
            Locale.pick locale { nb = "Sak #", en = "Ticket #" } ++ String.fromInt id

        TicketAssist id ->
            Locale.pick locale { nb = "Sak #", en = "Ticket #" } ++ String.fromInt id

        TicketMerge id _ ->
            Locale.pick locale { nb = "Slå sammen #", en = "Merge #" } ++ String.fromInt id

        NewTicket ->
            Locale.pick locale { nb = "Ny sak", en = "New ticket" }

        Customers _ ->
            Locale.pick locale { nb = "Kunder", en = "Customers" }

        Customer id ->
            Locale.pick locale { nb = "Kunde #", en = "Customer #" } ++ String.fromInt id

        CustomerNew ->
            Locale.pick locale { nb = "Ny kunde", en = "New customer" }

        CustomerEdit _ ->
            Locale.pick locale { nb = "Rediger kunde", en = "Edit customer" }

        CustomerImport ->
            Locale.pick locale { nb = "Importer kunder", en = "Import customers" }

        Organisations _ ->
            Locale.pick locale { nb = "Organisasjoner", en = "Organisations" }

        Organisation id ->
            Locale.pick locale { nb = "Organisasjon #", en = "Organisation #" } ++ String.fromInt id

        OrganisationNew ->
            Locale.pick locale { nb = "Ny organisasjon", en = "New organisation" }

        OrganisationEdit _ ->
            Locale.pick locale { nb = "Rediger organisasjon", en = "Edit organisation" }

        Settings ->
            Locale.pick locale { nb = "Innstillinger", en = "Settings" }

        Notifications ->
            Locale.pick locale { nb = "Varsler", en = "Notifications" }

        Search _ ->
            Locale.pick locale { nb = "Søk", en = "Search" }

        Kb _ ->
            Locale.pick locale { nb = "Kunnskapsbase", en = "Knowledge base" }

        KbArticle _ ->
            Locale.pick locale { nb = "Artikkel", en = "Article" }

        KbNew ->
            Locale.pick locale { nb = "Ny artikkel", en = "New article" }

        KbEdit _ ->
            Locale.pick locale { nb = "Rediger artikkel", en = "Edit article" }

        KbHistory _ ->
            Locale.pick locale { nb = "Artikkelhistorikk", en = "Article history" }

        ReportSla _ ->
            Locale.pick locale { nb = "SLA-rapport", en = "SLA report" }

        ReportVolume _ ->
            Locale.pick locale { nb = "Volumrapport", en = "Volume report" }

        ReportCsat _ ->
            Locale.pick locale { nb = "Kundetilfredshet", en = "CSAT report" }

        ReportAgents _ ->
            Locale.pick locale { nb = "Agentrapport", en = "Agents report" }

        Shifts _ ->
            Locale.pick locale { nb = "Vaktplan", en = "Shift plan" }

        Survey _ ->
            Locale.pick locale { nb = "Hvordan gjorde vi det?", en = "How did we do?" }

        NotFound ->
            Locale.pick locale { nb = "Fant ikke siden", en = "Page not found" }
