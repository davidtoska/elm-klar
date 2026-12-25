module Kinds exposing (audit, customers, drivers, orders, routes, vehicles)

{-| What differs between the server lists of Fleet (`Lists.Kind`): the resource, the page's path,
the parameters the list owns, the row decoder and what a quick filter does.
-}

import Api exposing (Order)
import Api.Admin as Admin
import Api.Customers as Customers
import Api.Drivers as Drivers
import Api.Routes as Routes
import Api.Vehicles as Vehicles
import Klar.Date as Date
import Lists
import Route
import Time


orders : Time.Zone -> Time.Posix -> Lists.Kind Order
orders zone now =
    { name = "orders", path = Route.toPath Route.Orders, params = [ "status", "window", "from", "to", "depot", "customer", "import", "area", "failedOn" ], decoder = Api.orderDecoder, quick = Lists.quick zone now, ruled = True, views = Just "orders", keyBase = "orders-" ++ String.fromInt (Time.posixToMillis now) }


{-| The audit log's filters are controls of the page: each sends `Lists.Quick "<name>=<value>"`,
where the period is two dates, and an empty value clears the filter.
-}
audit : Lists.Kind Admin.AuditRow
audit =
    { name = "audit"
    , path = Route.toPath Route.Audit
    , params = [ "user", "action", "entity", "from", "to" ]
    , decoder = Admin.auditRowDecoder
    , ruled = False
    , views = Nothing
    , keyBase = "audit"
    , quick =
        \text params ->
            let
                given value =
                    if value == "" then
                        Nothing

                    else
                        Just value
            in
            case String.split "=" text of
                [ "period", value ] ->
                    case String.split "," value of
                        [ from, to ] ->
                            params |> Api.withParam "from" (Just from) |> Api.withParam "to" (Just to)

                        _ ->
                            params |> Api.withParam "from" Nothing |> Api.withParam "to" Nothing

                [ name, value ] ->
                    Api.withParam name (given value) params

                _ ->
                    params
    }


customers : Lists.Kind Customers.Row
customers =
    { name = "customers"
    , path = Route.toPath Route.Customers
    , params = [ "status", "segment" ]
    , decoder = Customers.rowDecoder
    , ruled = False
    , views = Nothing
    , keyBase = "customers"
    , quick =
        \name params ->
            Api.withParam "segment"
                (if name == "all" then
                    Nothing

                 else
                    Just name
                )
                params
    }


drivers : Lists.Kind Drivers.Row
drivers =
    { name = "drivers"
    , path = Route.toPath Route.Drivers
    , params = [ "status", "licence" ]
    , decoder = Drivers.rowDecoder
    , ruled = False
    , views = Nothing
    , keyBase = "drivers"
    , quick =
        \name params ->
            Api.withParam "licence"
                (if name == "all" then
                    Nothing

                 else
                    Just name
                )
                params
    }


vehicles : Lists.Kind Vehicles.Row
vehicles =
    { name = "vehicles"
    , path = Route.toPath Route.Vehicles
    , params = [ "status", "kind", "serviceDue" ]
    , decoder = Vehicles.rowDecoder
    , ruled = False
    , views = Nothing
    , keyBase = "vehicles"
    , quick =
        \name params ->
            let
                cleared =
                    params |> Api.withParam "kind" Nothing |> Api.withParam "serviceDue" Nothing
            in
            case name of
                "all" ->
                    cleared

                "serviceDue" ->
                    Api.withParam "serviceDue" (Just "1") cleared

                _ ->
                    Api.withParam "kind" (Just name) cleared
    }


routes : Time.Zone -> Time.Posix -> Lists.Kind Routes.Row
routes zone now =
    { name = "routes"
    , path = Route.toPath Route.Routes
    , params = [ "status", "window", "from", "to", "violations" ]
    , decoder = Routes.rowDecoder
    , ruled = True
    , views = Just "routes"
    , keyBase = "routes-" ++ String.fromInt (Time.posixToMillis now)
    , quick = routesQuick zone now
    }


{-| The quick filters of the routes list: each replaces the status, the dates and the violation
filter and keeps the rest. `allDates` only lifts the server's default window.
-}
routesQuick : Time.Zone -> Time.Posix -> String -> List ( String, String ) -> List ( String, String )
routesQuick zone now name params =
    let
        cleared =
            params
                |> Api.withParam "status" Nothing
                |> Api.withParam "from" Nothing
                |> Api.withParam "to" Nothing
                |> Api.withParam "window" Nothing
                |> Api.withParam "violations" Nothing

        today =
            Date.fromPosix zone now |> Date.toIso
    in
    case name of
        "allDates" ->
            Api.withParam "window" (Just "all") params

        "violations" ->
            Api.withParam "violations" (Just "yes") cleared

        "out" ->
            Api.withParam "status" (Just "out") cleared

        "today" ->
            cleared |> Api.withParam "from" (Just today) |> Api.withParam "to" (Just today)

        _ ->
            cleared
