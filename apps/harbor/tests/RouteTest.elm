module RouteTest exposing (suite)

import Expect
import Klar.Locale as Locale
import Route exposing (Page(..), Route)
import Test exposing (Test, describe, test)
import Url exposing (Url)


url : String -> Url
url fragment =
    { protocol = Url.Http, host = "localhost", port_ = Nothing, path = "/", query = Nothing, fragment = Just fragment }


routes : List Route
routes =
    List.concat
        [ [ Route "harbor" Home, Route "harbor" Work, Route "cove" (Report "delivery"), Route "harbor" Settings, Route "harbor" Search, Route "harbor" Audit ]
        , List.map (\kind -> Route "harbor" (Kind kind)) Route.kinds
        , List.map (\kind -> Route "cove" (Item kind (kind ++ "-1"))) Route.kinds
        , [ Route "harbor" (Item "customers" "new"), Route "harbor" (Edit "customers" "harbor-customer-beacon") ]
        , [ Route "harbor" Portal, Route "harbor" (PortalOffer "harbor-quotation-1"), Route "cove" (PortalOrder "cove-order-1"), Route "harbor" (Recovery "harbor-order-1") ]
        , [ Route "harbor" (NotFound "nowhere"), Route "harbor" (NotFound "orders/a/b"), Route "harbor" (NotFound "work/extra") ]
        ]


suite : Test
suite =
    describe "Route"
        [ test "parse (href route) is the route for every route" <|
            \_ ->
                routes
                    |> List.filter (\route -> Route.parse (url (String.dropLeft 1 (Route.href route))) /= route)
                    |> Expect.equal []
        , test "an empty address is the work page of Harbor Supply" <|
            \_ ->
                Route.parse { protocol = Url.Http, host = "localhost", port_ = Nothing, path = "/", query = Nothing, fragment = Nothing }
                    |> Expect.equal (Route "harbor" Home)
        , test "the addresses of the administration read as the pages (H25)" <|
            \_ ->
                List.map (url >> Route.parse) [ "/harbor/admin/people", "/harbor/admin/audit" ]
                    |> Expect.equal [ Route "harbor" (Kind "memberships"), Route "harbor" Audit ]
        , test "a list query in the fragment is not part of the route and reads back whole (H10)" <|
            \_ ->
                ( Route.parse (url "/harbor/customers?search=fjord&size=25"), Route.query (url "/harbor/customers?search=fjord&size=25"), Route.withQuery "" )
                    |> Expect.equal ( Route "harbor" (Kind "customers"), "search=fjord&size=25", "" )
        , test "an unknown kind is not found, with the path kept" <|
            \_ ->
                Route.parse (url "/harbor/gadgets/7") |> Expect.equal (Route "harbor" (NotFound "gadgets/7"))
        , test "the audit log and the reports name their permission, a record kind its area" <|
            \_ ->
                List.map Route.permission [ Route "harbor" Audit, Route "harbor" (Report "sales"), Route "harbor" (Kind "orders"), Route "harbor" (Item "invoices" "x"), Route "harbor" Settings, Route "harbor" (Kind "products") ]
                    |> Expect.equal [ Just "audit.read", Just "reports.read", Just "sales.read", Just "finance.read", Nothing, Nothing ]
        , test "a portal offer and order name the quotation and the order for commands, and need no area permission" <|
            \_ ->
                ( List.map Route.kind [ Route "harbor" Portal, Route "harbor" (PortalOffer "q"), Route "harbor" (PortalOrder "o") ]
                , List.map Route.record [ Route "harbor" (PortalOffer "q"), Route "harbor" (PortalOrder "o") ]
                , Route.permission (Route "harbor" (PortalOffer "q"))
                )
                    |> Expect.equal ( [ "portal", "quotations", "orders" ], [ "q", "o" ], Nothing )
        , test "the batch and ledger addresses of the plan read as the stock routes (H16)" <|
            \_ ->
                [ "/harbor/stock/batches/b-1", "/harbor/stock/movements", "/harbor/stock" ]
                    |> List.map (\fragment -> Route.parse (url fragment))
                    |> Expect.equal [ Route "harbor" (Item "stock" "b-1"), Route "harbor" (Kind "movements"), Route "harbor" (Kind "stock") ]
        , test "purchases need the supply area (H17), and replenishment a right no supplier has" <|
            \_ ->
                List.map Route.permission [ Route "harbor" (Kind "replenishment"), Route "harbor" (Item "purchases" "p-1") ]
                    |> Expect.equal [ Just "replenishment.read", Just "supply.read" ]
        , test "the pages that make or change a record need the right to do it (harbor-1-16)" <|
            \_ ->
                List.map (\page -> Route.permission (Route "harbor" page)) [ Item "customers" "new", Item "products" "new", Edit "customers" "c-1", Edit "products" "p-1" ]
                    |> Expect.equal [ Just "customers.create", Just "products.create", Just "customers.edit", Just "products.edit" ]
        , test "the title follows the route and the language" <|
            \_ ->
                ( Route.title Locale.en (Route "harbor" (Kind "orders")), Route.title Locale.nb (Route "harbor" (Kind "orders")), Route.title Locale.en (Route "harbor" Settings) )
                    |> Expect.equal ( "Orders", "Ordrer", "Settings" )
        ]
