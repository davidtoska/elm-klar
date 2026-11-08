module Copy exposing (area, description, label, text)

import Dict
import Klar.Locale as Locale


label : String -> String
label kind =
    Dict.get kind
        (Dict.fromList
            [ ( "work", "My work" ), ( "customers", "Customers" ), ( "requests", "Requests" ), ( "products", "Product catalogue" ), ( "suppliers", "Suppliers" ), ( "quotations", "Quotations" ), ( "orders", "Orders" ), ( "order-changes", "Order changes" ), ( "rfqs", "Supplier requests" ), ( "offers", "Supplier offers" ), ( "purchases", "Purchases" ), ( "receipts", "Receipts" ), ( "stock", "Inventory" ), ( "warehouses", "Warehouses" ), ( "transfers", "Transfers" ), ( "projects", "Projects" ), ( "work-items", "Assigned work" ), ( "bookings", "Capacity & bookings" ), ( "shipments", "Deliveries" ), ( "returns", "Returns" ), ( "incidents", "Incidents" ), ( "invoices", "Invoices" ), ( "credits", "Credits" ), ( "payments", "Settlements" ), ( "documents", "Knowledge" ), ( "ai-runs", "AI workbench" ), ( "proposals", "Review suggestions" ), ( "workflow-definitions", "Workflow studio" ), ( "workflow-runs", "Run operations" ), ( "imports", "Data imports" ), ( "notifications", "Notifications" ), ( "connectors", "Integrations" ), ( "outbox", "Simulated outbox" ), ( "reports", "Reports" ), ( "memberships", "People & access" ), ( "bulk-jobs", "Bulk operations" ) ]
        )
        |> Maybe.withDefault kind


area : String -> String
area kind =
    if List.member kind [ "customers", "requests", "quotations", "orders", "invoices", "credits", "payments" ] then
        "Customers and sales"

    else if List.member kind [ "products", "suppliers", "purchases", "receipts", "stock", "warehouses", "transfers" ] then
        "Supply and inventory"

    else if List.member kind [ "projects", "work-items", "bookings", "shipments", "returns", "incidents" ] then
        "Delivery and projects"

    else if List.member kind [ "documents", "ai-runs", "proposals", "workflow-definitions", "workflow-runs" ] then
        "Knowledge and AI"

    else if List.member kind [ "imports", "connectors", "outbox" ] then
        "Administration"

    else
        "My work"


description : String -> String
description kind =
    case kind of
        "requests" ->
            "Turn customer requirements into clear, reviewable commitments."

        "quotations" ->
            "Prepare the offer, obtain independent review and share the exact approved revision."

        "orders" ->
            "Accepted terms, eligible stock and every delivery — one connected record."

        "stock" ->
            "Physical goods, active reservations and quality holds, backed by the movement ledger."

        "purchases" ->
            "Resolve shortages with independently approved, traceable supplier commitments."

        "ai-runs" ->
            "Prepare with a deterministic local assistant. Evidence and human authority come first."

        "workflow-definitions" ->
            "Versioned ordered processes. Published definitions remain immutable."

        "imports" ->
            "Prepare and inspect a price change plan before committing every accepted row together."

        _ ->
            "Shared operational records with explicit responsibility, revisions and evidence."


text : Locale.Locale -> String -> String
text locale english =
    Locale.pick locale
        { en = english
        , nb = Dict.get english translations |> Maybe.withDefault english
        }


translations : Dict.Dict String String
translations =
    Dict.fromList
        [ ( "Supplier requests", "Leverandørforespørsler" )
        , ( "Supplier offers", "Leverandørtilbud" )
        , ( "Order changes", "Ordreendringer" )
        , ( "My work", "Mitt arbeid" )
        , ( "Customers and sales", "Kunder og salg" )
        , ( "Supply and inventory", "Innkjøp og lager" )
        , ( "Delivery and projects", "Levering og prosjekter" )
        , ( "Knowledge and AI", "Kunnskap og KI" )
        , ( "Administration", "Administrasjon" )
        , ( "Customers", "Kunder" )
        , ( "Requests", "Forespørsler" )
        , ( "Product catalogue", "Produktkatalog" )
        , ( "Suppliers", "Leverandører" )
        , ( "Quotations", "Tilbud" )
        , ( "Orders", "Ordrer" )
        , ( "Purchases", "Innkjøp" )
        , ( "Receipts", "Varemottak" )
        , ( "Inventory", "Lagerbeholdning" )
        , ( "Warehouses", "Lagere" )
        , ( "Transfers", "Overføringer" )
        , ( "Projects", "Prosjekter" )
        , ( "Assigned work", "Tildelt arbeid" )
        , ( "Capacity & bookings", "Kapasitet og avtaler" )
        , ( "Deliveries", "Leveringer" )
        , ( "Returns", "Returer" )
        , ( "Incidents", "Avvik" )
        , ( "Invoices", "Fakturaer" )
        , ( "Credits", "Kreditnotaer" )
        , ( "Settlements", "Oppgjør" )
        , ( "Knowledge", "Kunnskap" )
        , ( "AI workbench", "KI-arbeidsbenk" )
        , ( "Review suggestions", "Vurder forslag" )
        , ( "Workflow studio", "Prosessverksted" )
        , ( "Run operations", "Prosesskjøringer" )
        , ( "Data imports", "Dataimport" )
        , ( "Notifications", "Varsler" )
        , ( "Integrations", "Integrasjoner" )
        , ( "Simulated outbox", "Simulert utboks" )
        , ( "Reports", "Rapporter" )
        , ( "Refresh", "Oppdater" )
        , ( "Sign out", "Logg ut" )
        , ( "Sign in", "Logg inn" )
        , ( "Organization", "Organisasjon" )
        , ( "Demo persona", "Demoperson" )
        , ( "Record", "Post" )
        , ( "State", "Status" )
        , ( "Revision", "Revisjon" )
        , ( "Last saved", "Sist lagret" )
        , ( "Open", "Åpne" )
        , ( "Actions", "Handlinger" )
        , ( "Related work", "Relatert arbeid" )
        , ( "Evidence & history", "Dokumentasjon og historikk" )
        , ( "Save draft", "Lagre utkast" )
        , ( "Recover saved draft", "Gjenopprett lagret utkast" )
        , ( "Review and submit", "Kontroller og send inn" )
        , ( "Cancel editing", "Avbryt redigering" )
        , ( "Check command outcome", "Kontroller resultatet" )
        , ( "Retry exact command", "Prøv samme kommando igjen" )
        , ( "Export all matching", "Eksporter alle treff" )
        , ( "No matching records", "Ingen treff" )
        , ( "Next action", "Neste handling" )
        , ( "Search records", "Søk i poster" )
        , ( "Your workspace", "Ditt arbeidsområde" )
        , ( "Small learning dataset", "Lite læringsdatasett" )
        , ( "Synthetic data · local demo", "Syntetiske data · lokal demo" )
        , ( "Draft saved", "Utkast lagret" )
        , ( "Saved", "Lagret" )
        , ( "Compact", "Kompakt" )
        , ( "Comfortable", "Romslig" )
        , ( "English", "English" )
        , ( "Norwegian", "Norsk" )
        ]
