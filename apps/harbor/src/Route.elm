module Route exposing
    ( Page(..)
    , Route
    , forKind
    , forPerson
    , forRecord
    , home
    , href
    , kind
    , kinds
    , listHref
    , newRfq
    , parse
    , permission
    , query
    , record
    , title
    , withQuery
    )

{-| Fragment routes `#/{org}/...` (SPEC 9.3 keeps them): `parse`, `href` and `title`, with
`parse (href route) == route` for every route of the table (RouteTest).

    #/harbor/home                  Home         (the dashboard, H22)
    #/harbor/work                  Work         (what waits for the person, H26)
    #/harbor/reports/sales         Report "sales"  (delivery and receivables too; `#/harbor/reports` is the first)
    #/harbor/search?q=beacon       Search       (every kind the person may read, H24)
    #/harbor/settings              Settings
    #/harbor/audit                 Audit        (needs audit.read, H25)
    #/harbor/orders                Kind "orders"
    #/harbor/orders/harbor-O1      Item "orders" "harbor-O1"
    #/harbor/orders/o-1/recovery   Recovery "o-1"  (the recovery plan, H41)
    #/harbor/customers/new         Item "customers" "new"     (the customer form, H10)
    #/harbor/customers/c-1/edit    Edit "customers" "c-1"     (the customer form, H10)
    #/harbor/products/new          Item "products" "new"      (the product form, H28)
    #/harbor/products/p-1/edit     Edit "products" "p-1"      (the product form, H28)
    #/harbor/counts/count-1        Item "counts" "count-1"  (a cycle count, H38)
    #/harbor/price-lists/harbor-pricelist-standard  Item "price-lists" ...  (a price list, H37)
    #/harbor/price-changes/pc-1    Item "price-changes" "pc-1"  (a price change, H37)
    #/harbor/imports/prices        Item "imports" "prices"   (the price import in five steps, H42)
    #/harbor/suppliers/new         Item "suppliers" "new"     (the supplier form, H30; edit as above)
    #/harbor/rfqs/new?product=p-1  Item "rfqs" "new"          (the request for offers, H30)
    #/harbor/returns/new?order=o-1 Item "returns" "new"       (a return in three steps, H31)
    #/harbor/stock                 Kind "stock"  (stock levels, H16)
    #/harbor/stock/harbor-b1       Item "stock" "harbor-b1"  (a batch; `#/harbor/stock/batches/harbor-b1` reads the same)
    #/harbor/movements             Kind "movements"  (the stock ledger; `#/harbor/stock/movements` too)
    #/harbor/portal                Portal       (the customer portal, H15)
    #/harbor/portal/offers/q-1     PortalOffer "q-1"
    #/harbor/portal/orders/o-1     PortalOrder "o-1"
    #/harbor/anything/else         NotFound "anything/else"

-}

import Copy
import Klar.Locale exposing (Locale)
import Url exposing (Url)
import Url.Builder


type Page
    = Home
    | Work
    | Report String
    | Search
    | Settings
    | Audit
    | Portal
    | Print String String
    | PortalOffer String
    | PortalOrder String
    | Recovery String
    | Kind String
    | Item String String
    | Edit String String
    | NotFound String


type alias Route =
    { org : String, page : Page }


{-| The record kinds the server lists (`resourceKinds` in `server/http.go`): the generic list
and record pages. Any other first segment is not found.
-}
kinds : List String
kinds =
    [ "attachments", "memberships", "bulk-jobs", "customers", "requests", "products", "suppliers", "quotations", "orders", "order-changes", "rfqs", "offers", "purchases", "replenishment", "receiving", "receipts", "stock", "movements", "warehouses", "transfers", "projects", "work-items", "bookings", "schedule", "shipments", "delivery-board", "returns", "incidents", "invoices", "matching", "credits", "payments", "documents", "ai-runs", "proposals", "workflow-definitions", "workflow-runs", "imports", "notifications", "connectors", "outbox", "policies", "price-lists", "price-changes", "counts" ]


home : String -> Route
home org =
    Route org Home


{-| The list of a kind; "home" is the dashboard.
-}
forKind : String -> String -> Route
forKind org name =
    case name of
        "home" ->
            Route org Home

        "work" ->
            Route org Work

        "portal" ->
            Route org Portal

        "search" ->
            Route org Search

        "audit" ->
            Route org Audit

        "report-sales" ->
            Route org (Report "sales")

        "report-delivery" ->
            Route org (Report "delivery")

        "report-receivables" ->
            Route org (Report "receivables")

        _ ->
            Route org (Kind name)


forRecord : String -> String -> String -> Route
forRecord org name id =
    if id == "" then
        forKind org name

    else
        Route org (Item name id)


{-| The page a person opens a record on: a customer has its offers and orders in the portal.
-}
forPerson : String -> String -> String -> String -> Route
forPerson role org name id =
    case ( role, name ) of
        ( "customer", "orders" ) ->
            Route org (PortalOrder id)

        ( "customer", "quotations" ) ->
            Route org (PortalOffer id)

        _ ->
            forRecord org name id


parse : Url -> Route
parse url =
    case url.fragment |> Maybe.withDefault "" |> String.split "?" |> List.head |> Maybe.withDefault "" |> String.split "/" |> List.filter ((/=) "") of
        [] ->
            Route "harbor" Home

        [ org ] ->
            Route org Home

        org :: rest ->
            Route org (pageOf rest)


{-| The query of a list inside the fragment (`#/harbor/customers?search=fjord`), without the `?`.
-}
query : Url -> String
query url =
    case url.fragment |> Maybe.withDefault "" |> String.split "?" of
        _ :: rest ->
            String.join "?" rest

        [] ->
            ""


{-| A list query as the end of an address: "" or "?search=fjord".
-}
withQuery : String -> String
withQuery q =
    if q == "" then
        ""

    else
        "?" ++ q


pageOf : List String -> Page
pageOf segments =
    case segments of
        [ "home" ] ->
            Home

        [ "work" ] ->
            Work

        [ "reports" ] ->
            Report "sales"

        [ "reports", name ] ->
            if List.member name [ "sales", "delivery", "receivables" ] then
                Report name

            else
                NotFound ("reports/" ++ name)

        [ "search" ] ->
            Search

        [ "settings" ] ->
            Settings

        [ "audit" ] ->
            Audit

        [ "admin", "audit" ] ->
            Audit

        [ "admin", "people" ] ->
            Kind "memberships"

        [ "admin", "policies" ] ->
            Kind "policies"

        [ "admin", "integrations" ] ->
            Kind "outbox"

        [ "portal" ] ->
            Portal

        [ "print", doc, id ] ->
            Print doc id

        [ "portal", "offers", id ] ->
            PortalOffer id

        [ "portal", "orders", id ] ->
            PortalOrder id

        [ "stock", "batches", id ] ->
            Item "stock" id

        [ "stock", "movements" ] ->
            Kind "movements"

        [ "shipments", "board" ] ->
            Kind "delivery-board"

        [ "shipments", "pick" ] ->
            Kind "delivery-board"

        [ name ] ->
            if List.member name kinds then
                Kind name

            else
                NotFound name

        [ name, id ] ->
            if List.member name kinds then
                Item name id

            else
                NotFound (name ++ "/" ++ id)

        [ "orders", id, "recovery" ] ->
            Recovery id

        [ "customers", id, "edit" ] ->
            Edit "customers" id

        [ "products", id, "edit" ] ->
            Edit "products" id

        [ "suppliers", id, "edit" ] ->
            Edit "suppliers" id

        _ ->
            NotFound (String.join "/" segments)


href : Route -> String
href route =
    "#/"
        ++ route.org
        ++ (case route.page of
                Home ->
                    "/home"

                Work ->
                    "/work"

                Report name ->
                    "/reports/" ++ name

                Search ->
                    "/search"

                Settings ->
                    "/settings"

                Audit ->
                    "/audit"

                Portal ->
                    "/portal"

                Print doc id ->
                    "/print/" ++ doc ++ "/" ++ id

                PortalOffer id ->
                    "/portal/offers/" ++ id

                PortalOrder id ->
                    "/portal/orders/" ++ id

                Recovery id ->
                    "/orders/" ++ id ++ "/recovery"

                Kind name ->
                    "/" ++ name

                Item name id ->
                    "/" ++ name ++ "/" ++ id

                Edit name id ->
                    "/" ++ name ++ "/" ++ id ++ "/edit"

                NotFound path ->
                    "/" ++ path
           )


{-| The address of a list by the server's kind and query: the levels of a product in a warehouse
are the page "stock".
-}
listHref : String -> String -> String -> String
listHref org name q =
    href
        (forKind org
            (if name == "stock-levels" then
                "stock"

             else
                name
            )
        )
        ++ withQuery q


{-| The key of the page in the navigation and in the server's paths: the kind, or the name of
a screen.
-}
kind : Route -> String
kind route =
    case route.page of
        Home ->
            "home"

        Work ->
            "work"

        Report name ->
            "report-" ++ name

        Search ->
            "search"

        Settings ->
            "settings"

        Audit ->
            "audit"

        Portal ->
            "portal"

        Print _ _ ->
            "print"

        PortalOffer _ ->
            "quotations"

        PortalOrder _ ->
            "orders"

        Recovery _ ->
            "orders"

        Kind name ->
            name

        Item name _ ->
            name

        Edit name _ ->
            name

        NotFound _ ->
            ""


{-| A new request for offers with what is known already in its address.
-}
newRfq : String -> { product : String, quantity : Int, warehouse : String, needBy : String, order : String } -> String
newRfq org known =
    href (Route org (Item "rfqs" "new"))
        ++ Url.Builder.toQuery
            (List.filterMap
                (\( name, value ) ->
                    if value == "" then
                        Nothing

                    else
                        Just (Url.Builder.string name value)
                )
                [ ( "product", known.product ), ( "quantity", String.fromInt known.quantity ), ( "warehouse", known.warehouse ), ( "needBy", known.needBy ), ( "order", known.order ) ]
            )


{-| The record id, or "" on a page that is not one record.
-}
record : Route -> String
record route =
    case route.page of
        Item _ id ->
            id

        Edit _ id ->
            id

        PortalOffer id ->
            id

        PortalOrder id ->
            id

        Recovery id ->
            id

        Print _ id ->
            id

        _ ->
            ""


{-| The name of the page for the heading, the document title and the navigation.
-}
title : Locale -> Route -> String
title locale route =
    case route.page of
        Home ->
            Copy.kind locale "home"

        Work ->
            Copy.kind locale "work"

        Report name ->
            Copy.kind locale ("report-" ++ name)

        Search ->
            Copy.kind locale "search"

        Settings ->
            Copy.settings locale

        Audit ->
            Copy.auditLog locale

        Portal ->
            Copy.kind locale "portal"

        Print "invoice" _ ->
            Copy.kind locale "invoices"

        Print "credit-note" _ ->
            Copy.kind locale "credits"

        Print "quotation" _ ->
            Copy.kind locale "quotations"

        Print "purchase-order" _ ->
            Copy.kind locale "purchases"

        Print _ _ ->
            Copy.kind locale "delivery-board"

        PortalOffer _ ->
            Copy.kind locale "portal"

        PortalOrder _ ->
            Copy.kind locale "portal"

        Recovery _ ->
            Copy.kind locale "orders"

        Kind name ->
            Copy.kind locale name

        Item name _ ->
            Copy.kind locale name

        Edit name _ ->
            Copy.kind locale name

        NotFound _ ->
            Copy.notFound locale


{-| The permission a route needs, from the area read permissions of the server
(`areaOf` in `server/permissions.go`), or Nothing when a session is enough.
-}
permission : Route -> Maybe String
permission route =
    case route.page of
        Report _ ->
            Just "reports.read"

        Audit ->
            Just "audit.read"

        Print "invoice" _ ->
            Just "finance.read"

        Print "credit-note" _ ->
            Just "finance.read"

        Print "quotation" _ ->
            Just "sales.read"

        Print "purchase-order" _ ->
            Just "supply.read"

        Print _ _ ->
            Just "delivery.read"

        Kind name ->
            areaPermission name

        Item "customers" "new" ->
            Just "customers.create"

        Item "products" "new" ->
            Just "products.create"

        Item "suppliers" "new" ->
            Just "suppliers.create"

        Item "rfqs" "new" ->
            Just "rfqs.create"

        Item "returns" "new" ->
            Just "returns.create"

        Item "imports" "prices" ->
            Just "imports.create"

        Edit name _ ->
            Just (name ++ ".edit")

        Item name _ ->
            areaPermission name

        _ ->
            Nothing


areaPermission : String -> Maybe String
areaPermission name =
    if List.member name [ "customers", "requests", "quotations", "orders", "order-changes" ] then
        Just "sales.read"

    else if List.member name [ "suppliers", "purchases", "rfqs", "offers" ] then
        Just "supply.read"

    else if name == "replenishment" then
        Just "replenishment.read"

    else if List.member name [ "stock", "movements", "warehouses", "receipts", "receiving", "transfers", "counts" ] then
        Just "stock.read"

    else if List.member name [ "shipments", "delivery-board", "work-items", "projects", "bookings", "schedule" ] then
        Just "delivery.read"

    else if List.member name [ "invoices", "credits", "payments" ] then
        Just "finance.read"

    else if List.member name [ "returns", "incidents" ] then
        Just "quality.read"

    else if name == "matching" then
        Just "invoices.accept-variance"

    else if name == "memberships" then
        Just "admin.people"

    else if List.member name [ "price-lists", "price-changes", "imports" ] then
        Just "margin.read"

    else if name == "policies" then
        Just "audit.read"

    else if List.member name [ "connectors", "outbox", "bulk-jobs" ] then
        Just "admin.integrations"

    else
        Nothing
