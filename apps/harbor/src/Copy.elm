module Copy exposing
    ( all
    , area
    , auditLog
    , cancelEditing
    , checkOutcome
    , comfortable
    , compact
    , counted
    , demoUsers
    , describe
    , description
    , email
    , evidenceHistory
    , exportMatching
    , kind
    , languageToggle
    , lastSaved
    , nextAction
    , noMatching
    , notFound
    , open
    , organization
    , password
    , pick
    , record
    , recoverDraft
    , refresh
    , relatedWork
    , retryCommand
    , reviewAndSubmit
    , revision
    , saveDraft
    , searchRecords
    , settings
    , signIn
    , signOut
    , state
    , syntheticData
    , yourWorkspace
    )

{-| The texts several pages share, one function per text (COMMON 1.13). The shell, the
settings page and the edges are in `Copy.Shell`.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


{-| A number with its noun: "1 order", "3 orders".
-}
counted : Int -> String -> String -> String
counted n one many =
    String.fromInt n
        ++ " "
        ++ (if n == 1 then
                one

            else
                many
           )


{-| The name of a record kind (and of the two home screens).
-}
kind : Locale -> String -> String
kind locale name =
    case name of
        "home" ->
            pick locale "Home" "Hjem"

        "work" ->
            pick locale "My work" "Mitt arbeid"

        "audit" ->
            auditLog locale

        "search" ->
            pick locale "Search" "Søk"

        "customers" ->
            pick locale "Customers" "Kunder"

        "requests" ->
            pick locale "Requests" "Forespørsler"

        "portal" ->
            pick locale "Customer portal" "Kundeportal"

        "products" ->
            pick locale "Product catalogue" "Produktkatalog"

        "suppliers" ->
            pick locale "Suppliers" "Leverandører"

        "quotations" ->
            pick locale "Quotations" "Tilbud"

        "orders" ->
            pick locale "Orders" "Ordrer"

        "order-changes" ->
            pick locale "Order changes" "Ordreendringer"

        "rfqs" ->
            pick locale "Requests for offers" "Tilbudsforespørsler"

        "offers" ->
            pick locale "Supplier offers" "Leverandørtilbud"

        "purchases" ->
            pick locale "Purchases" "Innkjøp"

        "replenishment" ->
            pick locale "Replenishment" "Etterfylling"

        "receiving" ->
            pick locale "Receiving" "Varemottak (skranke)"

        "schedule" ->
            pick locale "Schedule" "Tidsplan"

        "delivery-board" ->
            pick locale "Delivery board" "Leveringstavle"

        "receipts" ->
            pick locale "Receipts" "Varemottak"

        "stock" ->
            pick locale "Inventory" "Lagerbeholdning"

        "movements" ->
            pick locale "Stock ledger" "Lagerbevegelser"

        "warehouses" ->
            pick locale "Warehouses" "Lagre"

        "transfers" ->
            pick locale "Transfers" "Overføringer"

        "projects" ->
            pick locale "Projects" "Prosjekter"

        "work-items" ->
            pick locale "Assigned work" "Tildelt arbeid"

        "bookings" ->
            pick locale "Capacity & bookings" "Kapasitet og avtaler"

        "shipments" ->
            pick locale "Deliveries" "Leveringer"

        "returns" ->
            pick locale "Returns" "Returer"

        "counts" ->
            pick locale "Cycle counts" "Varetellinger"

        "price-lists" ->
            pick locale "Price lists" "Prislister"

        "price-changes" ->
            pick locale "Price changes" "Prisendringer"

        "incidents" ->
            pick locale "Incidents" "Avvik"

        "invoices" ->
            pick locale "Invoices" "Fakturaer"

        "matching" ->
            pick locale "Invoice matching" "Fakturaavstemming"

        "credits" ->
            pick locale "Credits" "Kreditnotaer"

        "payments" ->
            pick locale "Settlements" "Oppgjør"

        "documents" ->
            pick locale "Knowledge" "Kunnskap"

        "ai-runs" ->
            pick locale "AI workbench" "KI-arbeidsbenk"

        "proposals" ->
            pick locale "Review suggestions" "Vurder forslag"

        "workflow-definitions" ->
            pick locale "Workflow studio" "Prosessverksted"

        "workflow-runs" ->
            pick locale "Run operations" "Prosesskjøringer"

        "imports" ->
            pick locale "Data imports" "Dataimport"

        "notifications" ->
            pick locale "Notifications" "Varsler"

        "connectors" ->
            pick locale "Integrations" "Integrasjoner"

        "outbox" ->
            pick locale "Simulated outbox" "Simulert utboks"

        "report-sales" ->
            pick locale "Sales report" "Salgsrapport"

        "report-delivery" ->
            pick locale "Delivery report" "Leveringsrapport"

        "report-receivables" ->
            pick locale "Receivables report" "Fordringsrapport"

        "policies" ->
            pick locale "Approval policies" "Godkjenningsregler"

        "memberships" ->
            pick locale "People & access" "Personer og tilgang"

        "bulk-jobs" ->
            pick locale "Bulk operations" "Masseoperasjoner"

        "attachments" ->
            pick locale "Attachments" "Vedlegg"

        other ->
            other


{-| The navigation area a kind belongs to, by its English name as the key of `areaTitle`.
-}
area : Locale -> String -> String
area locale name =
    case name of
        "sales" ->
            pick locale "Customers and sales" "Kunder og salg"

        "supply" ->
            pick locale "Supply and inventory" "Innkjøp og lager"

        "delivery" ->
            pick locale "Delivery and projects" "Levering og prosjekter"

        "knowledge" ->
            pick locale "Knowledge and AI" "Kunnskap og KI"

        "admin" ->
            pick locale "Administration" "Administrasjon"

        "yours" ->
            pick locale "Your workspace" "Ditt arbeidsområde"

        _ ->
            pick locale "Overview" "Oversikt"


description : Locale -> String -> String
description locale name =
    case name of
        "requests" ->
            pick locale "Turn customer requirements into clear, reviewable commitments." "Gjør kundens behov om til tydelige forpliktelser som kan vurderes."

        "quotations" ->
            pick locale "Prepare the offer, obtain independent review and share the exact approved revision." "Lag tilbudet, få uavhengig vurdering og del nøyaktig den godkjente revisjonen."

        "orders" ->
            pick locale "Accepted terms, eligible stock and every delivery — one connected record." "Godkjente vilkår, tilgjengelig lager og hver levering i én sammenhengende post."

        "stock" ->
            pick locale "Physical goods, active reservations and quality holds, backed by the movement ledger." "Fysiske varer, aktive reservasjoner og kvalitetssperrer, støttet av bevegelsesloggen."

        "receiving" ->
            pick locale "Receive purchases and transfers by line, with a scanner, damage and evidence." "Motta innkjøp og overføringer per linje, med skanner, skade og dokumentasjon."

        "replenishment" ->
            pick locale "Products projected below their reorder point, turned into draft purchases." "Produkter beregnet under bestillingspunktet, gjort om til innkjøpsutkast."

        "purchases" ->
            pick locale "Resolve shortages with independently approved, traceable supplier commitments." "Løs mangler med uavhengig godkjente, sporbare leverandøravtaler."

        "ai-runs" ->
            pick locale "Prepare with a deterministic local assistant. Evidence and human authority come first." "Forbered med en deterministisk lokal assistent. Dokumentasjon og menneskelig myndighet kommer først."

        "workflow-definitions" ->
            pick locale "Versioned ordered processes. Published definitions remain immutable." "Versjonerte, ordnede prosesser. Publiserte definisjoner kan ikke endres."

        "imports" ->
            pick locale "Prepare and inspect a price change plan before committing every accepted row together." "Forbered og kontroller en prisendringsplan før alle godkjente rader bokføres samlet."

        "notifications" ->
            pick locale "What has happened with what you are responsible for." "Det som har skjedd med det du har ansvar for."

        "order-changes" ->
            pick locale "New delivery days for a part of an order. Commercial and planning approve them, and then the customer." "Nye leveringsdager for en del av en ordre. Kommersiell og planlegging godkjenner dem, og så kunden."

        _ ->
            ""


{-| The intro of a page: for the people of the organisation, or for a customer or supplier who sees
only what concerns them.
-}
describe : Bool -> Locale -> String -> String
describe outside locale name =
    if not outside then
        description locale name

    else
        case name of
            "requests" ->
                pick locale "What you have asked us for, and how far it has come." "Det du har bedt oss om, og hvor langt det er kommet."

            "purchases" ->
                pick locale "What has been ordered from you." "Det som er bestilt fra deg."

            "notifications" ->
                pick locale "What has happened with your orders and offers." "Det som har skjedd med ordrene og tilbudene dine."

            "order-changes" ->
                pick locale "A new delivery day for a part of your order. Accept it, or reject it and say why." "En ny leveringsdag for en del av ordren din. Godta den, eller avslå og si hvorfor."

            _ ->
                ""


all : Locale -> String
all locale =
    pick locale "All" "Alle"


refresh : Locale -> String
refresh locale =
    pick locale "Refresh" "Oppdater"


open : Locale -> String
open locale =
    pick locale "Open" "Åpne"


signOut : Locale -> String
signOut locale =
    pick locale "Sign out" "Logg ut"


signIn : Locale -> String
signIn locale =
    pick locale "Sign in" "Logg inn"


organization : Locale -> String
organization locale =
    pick locale "Organization" "Organisasjon"


email : Locale -> String
email locale =
    pick locale "Email" "E-post"


password : Locale -> String
password locale =
    pick locale "Password" "Passord"


demoUsers : Locale -> String
demoUsers locale =
    pick locale "Demo users" "Demobrukere"


yourWorkspace : Locale -> String
yourWorkspace locale =
    pick locale "Your workspace" "Ditt arbeidsområde"


syntheticData : Locale -> String
syntheticData locale =
    pick locale "Synthetic data · local demo" "Syntetiske data · lokal demo"


nextAction : Locale -> String
nextAction locale =
    pick locale "Next action" "Neste handling"


relatedWork : Locale -> String
relatedWork locale =
    pick locale "Related work" "Relatert arbeid"


evidenceHistory : Locale -> String
evidenceHistory locale =
    pick locale "Evidence & history" "Dokumentasjon og historikk"


record : Locale -> String
record locale =
    pick locale "Record" "Post"


state : Locale -> String
state locale =
    pick locale "State" "Status"


revision : Locale -> String
revision locale =
    pick locale "Revision" "Revisjon"


lastSaved : Locale -> String
lastSaved locale =
    pick locale "Last saved" "Sist lagret"


searchRecords : Locale -> String
searchRecords locale =
    pick locale "Search records" "Søk i poster"


noMatching : Locale -> String
noMatching locale =
    pick locale "No matching records" "Ingen treff"


exportMatching : Locale -> String
exportMatching locale =
    pick locale "Export all matching" "Eksporter alle treff"


saveDraft : Locale -> String
saveDraft locale =
    pick locale "Save draft" "Lagre utkast"


recoverDraft : Locale -> String
recoverDraft locale =
    pick locale "Recover saved draft" "Gjenopprett lagret utkast"


reviewAndSubmit : Locale -> String
reviewAndSubmit locale =
    pick locale "Review and submit" "Kontroller og send inn"


cancelEditing : Locale -> String
cancelEditing locale =
    pick locale "Cancel editing" "Avbryt redigering"


checkOutcome : Locale -> String
checkOutcome locale =
    pick locale "Check command outcome" "Kontroller resultatet"


retryCommand : Locale -> String
retryCommand locale =
    pick locale "Retry exact command" "Prøv samme kommando igjen"


compact : Locale -> String
compact locale =
    pick locale "Compact" "Kompakt"


comfortable : Locale -> String
comfortable locale =
    pick locale "Comfortable" "Romslig"


{-| The button that switches to the other language names that language.
-}
languageToggle : Locale -> String
languageToggle locale =
    pick locale "Norsk" "English"


settings : Locale -> String
settings locale =
    pick locale "Settings" "Innstillinger"


auditLog : Locale -> String
auditLog locale =
    pick locale "Audit log" "Revisjonslogg"


notFound : Locale -> String
notFound locale =
    pick locale "Not found" "Ikke funnet"
